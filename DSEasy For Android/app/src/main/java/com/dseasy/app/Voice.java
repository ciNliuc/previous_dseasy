package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;
import static com.dseasy.app.Ui.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.media.*;
import android.os.*;
import android.speech.tts.TextToSpeech;
import android.speech.tts.UtteranceProgressListener;
import android.text.*;
import android.util.Log;
import android.view.*;
import android.widget.*;

import org.json.*;

import java.io.*;
import java.nio.*;
import java.util.*;

final class Voice {
    final MainActivity a;
    volatile int generation, reading;
    volatile boolean active, recording;
    boolean hold, abort, sending;
    volatile float peak;
    TextView tip;
    View panel;
    Wave wave;
    DeepSeek request;
    volatile DeepSeek speech;
    volatile AudioTrack player;
    TextToSpeech tts;
    Chat chat;

    interface ReaderListener {
        void onReading(boolean on);
    }

    private volatile boolean readingActive;
    private ReaderListener activeOwner;
    private ReaderListener stateListener;

    boolean isReading() {
        return readingActive;
    }

    void setStateListener(ReaderListener listener) {
        stateListener = listener;
        if (listener != null) listener.onReading(readingActive);
    }

    private void beginReading(ReaderListener owner) {
        activeOwner = owner;
        readingActive = true;
        if (owner != null) owner.onReading(true);
        if (stateListener != null) stateListener.onReading(true);
    }

    private void finishReading(int id) {
        if (id != reading || !readingActive) return;
        reading++;
        readingActive = false;
        player = null;
        speech = null;
        ReaderListener owner = activeOwner;
        activeOwner = null;
        if (owner != null) owner.onReading(false);
        if (stateListener != null) stateListener.onReading(false);
    }

    Voice(MainActivity a) {
        this.a = a;
    }

    boolean begin(boolean longPress) {
        if (active || a.current.running() || !a.current.loaded) return false;
        if (a.store.token.isEmpty()) {
            a.settings.api();
            return false;
        }
        if (a.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)
                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            a.requestPermissions(new String[] {android.Manifest.permission.RECORD_AUDIO}, 81);
            return false;
        }
        a.hideKeyboard();
        stopReading();
        chat = a.current;
        active = recording = true;
        hold = longPress;
        abort = sending = false;
        peak = 0;
        a.haptic(a.root);
        int id = ++generation;
        wave = new Wave();
        LinearLayout v = a.row();
        panel = v;
        if (hold) {
            v.setOrientation(LinearLayout.VERTICAL);
            v.setGravity(CENTER);
            tip = a.txt("松手发送，上滑取消", 15, Color.WHITE);
            v.addView(tip);
            a.gap(v, 15);
            v.addView(wave, a.l(240, 54));
            a.root.addView(v, a.f(MATCH, 225, BOTTOM));
            mark(false);
        } else {
            a.surface(v, 27, false);
            a.pad(v, 6, 5);
            v.addView(a.icon("close", "取消录音", a.ink, 21, this::cancel), a.l(42, 42));
            v.addView(wave, a.weight());
            v.addView(a.icon("stop", "停止并转为草稿", a.ink, 24, () -> finish(false)), a.l(44, 42));
            var send = a.icon("go", "转写并发送", Color.WHITE, 22, () -> finish(true));
            send.setBackground(a.round(BLUE, 22));
            v.addView(send, a.l(40, 40));
            a.root.addView(v, a.f(MATCH, 54, BOTTOM, 12, 0, 12, a.keyboard ? 4 : 27));
        }
        a.composer.box.setVisibility(View.INVISIBLE);
        v.setClickable(true);
        v.setAlpha(0);
        v.animate().alpha(1).setDuration(180).start();
        IO.execute(() -> capture(id));
        return true;
    }

    void mark(boolean cancel) {
        if (!hold || !recording || tip == null) return;
        if (abort == cancel && panel.getBackground() != null) return;
        if (abort != cancel) a.haptic(a.root);
        abort = cancel;
        tip.setText(cancel ? "松手取消" : "松手发送，上滑取消");
        panel.setBackground(
                new android.graphics.drawable.GradientDrawable(
                        android.graphics.drawable.GradientDrawable.Orientation.BOTTOM_TOP,
                        new int[] {
                            cancel ? 0xfff05b69 : 0xff518afa,
                            cancel ? 0xdafe7885 : 0xd978acff,
                            Color.TRANSPARENT
                        }));
    }

    void finish(boolean send) {
        if (!recording) return;
        sending = send;
        recording = false;
        if (hold) tip.setText("正在转写…");
        else {
            var v = (LinearLayout) panel;
            v.removeAllViews();
            v.addView(a.icon("close", "取消转写", a.ink, 21, this::cancel), a.l(42, 42));
            v.addView(a.txt("正在转写…", 15, a.sub), a.weight());
            v.addView(new ProgressBar(a), a.l(32, 32));
        }
    }

    void cancel() {
        generation++;
        active = recording = false;
        if (request != null) request.cancel();
        request = null;
        if (panel != null) {
            a.root.removeView(panel);
            panel = null;
        }
        if (a.composer != null) a.composer.box.setVisibility(View.VISIBLE);
    }

    void capture(int id) {
        AudioRecord rec = null;
        File wav = new File(a.getCacheDir(), UUID.randomUUID() + ".wav");
        try {
            int rate = 16000,
                    channel = AudioFormat.CHANNEL_IN_MONO,
                    format = AudioFormat.ENCODING_PCM_16BIT;
            if (a.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)
                    != android.content.pm.PackageManager.PERMISSION_GRANTED)
                throw new SecurityException();
            rec =
                    new AudioRecord(
                            MediaRecorder.AudioSource.VOICE_RECOGNITION,
                            rate,
                            channel,
                            format,
                            Math.max(
                                    8192, AudioRecord.getMinBufferSize(rate, channel, format) * 2));
            if (generation != id) return;
            rec.startRecording();
            int n = 0;
            byte[] data = new byte[1024];
            try (RandomAccessFile f = new RandomAccessFile(wav, "rw")) {
                f.seek(44);
                while (recording && id == generation && n < rate * 120) {
                    int len = rec.read(data, 0, data.length);
                    if (len < 0) throw new IOException();
                    f.write(data, 0, len);
                    n += len;
                    int max = 0;
                    for (int i = 1; i < len; i += 2)
                        max =
                                Math.max(
                                        max,
                                        Math.abs((short) ((data[i] << 8) | (data[i - 1] & 255))));
                    peak = Math.min(1f, (float) Math.sqrt(max / 16000f));
                }
                rec.stop();
                rec.release();
                rec = null;
                if (id != generation) return;
                if (n < 6400) throw new IOException("录音太短");
                ByteBuffer h = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN);
                h.putInt(0x46464952)
                        .putInt(36 + n)
                        .putInt(0x45564157)
                        .putInt(0x20746d66)
                        .putInt(16)
                        .putShort((short) 1)
                        .putShort((short) 1)
                        .putInt(rate)
                        .putInt(2 * rate)
                        .putShort((short) 2)
                        .putShort((short) 16)
                        .putInt(0x61746164)
                        .putInt(n);
                f.seek(0);
                f.write(h.array());
            }
            a.ui.post(
                    () -> {
                        if (generation == id && recording) finish(false);
                    });
            DeepSeek api = new DeepSeek(a.store);
            request = api;
            if (id != generation) return;
            String result =
                    api.upload(wav, "recording.wav", "audio/wav", true).getString("text").trim();
            a.ui.post(
                    () -> {
                        if (generation != id || chat != a.current) return;
                        boolean send =
                                sending
                                        && chat.draft.isEmpty()
                                        && chat.files.isEmpty()
                                        && chat.quotes.isEmpty();
                        cancel();
                        if (result.isEmpty()) {
                            a.toast("没有录到任何消息");
                            return;
                        }
                        chat.draft += result;
                        a.composer.bind();
                        if (send) a.send();
                        else a.focus(a.composer.input);
                    });
        } catch (Exception e) {
            a.ui.post(
                    () -> {
                        if (id == generation) {
                            cancel();
                            a.toast("录音或转写失败，请检查麦克风和接口配置");
                        }
                    });
        } finally {
            if (rec != null) rec.release();
            wav.delete();
        }
    }

    class Wave extends View {
        final float[] history = new float[72];
        final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);

        Wave() {
            super(a);
            p.setStrokeCap(Paint.Cap.ROUND);
        }

        protected void onDraw(Canvas c) {
            if (!active) return;
            int n = history.length;
            System.arraycopy(history, 1, history, 0, n - 1);
            history[n - 1] = peak;
            float step = getWidth() / (float) n, mid = getHeight() / 2f;
            p.setColor(hold ? Color.WHITE : a.ink);
            p.setStrokeWidth(Math.max(2, step * .52f));
            for (int i = 0; i < n; i++) {
                float v = hold ? history[n - 1 - Math.abs(i - n / 2)] : history[i];
                float h =
                        Math.max(
                                1,
                                v * mid * .88f * (hold ? 1 - Math.abs(i - n / 2f) / (n / 2f) : 1));
                p.setAlpha(hold ? 225 : 80 + i * 2);
                c.drawLine(i * step, mid - h, i * step, mid + h, p);
            }
            if (recording) postInvalidateDelayed(32);
        }
    }

    void read(String text) {
        read(text, null);
    }

    void read(String text, ReaderListener owner) {
        if (text == null) return;
        String clean = text.trim();
        if (clean.isEmpty()) return;
        if (owner != null && readingActive && owner == activeOwner) {
            stopReading();
            return;
        }
        if (readingActive) stopReading();
        int id = ++reading;
        beginReading(owner);
        int voice = a.pref.getInt("voice", 0);
        Log.i("DSEasyTTS", "start id=" + id + " chars=" + clean.length() + " voice=" + voice
                + " api=" + !a.store.token.isEmpty());
        if (voice == 2 || a.store.token.isEmpty()) {
            speakSystem(clean, id);
            return;
        }
        DeepSeek api = new DeepSeek(a.store);
        speech = api;
        IO.execute(() -> readApi(api, clean, voice, id));
    }

    private void speakSystem(String text, int id) {
        if (tts != null) {
            speakTts(text, id);
            return;
        }
        tts =
                new TextToSpeech(
                        a,
                        status -> {
                            if (status != TextToSpeech.SUCCESS) {
                                if (reading == id && readingActive) {
                                    a.ui.post(
                                            () -> {
                                                a.toast("系统朗读初始化失败，可在设置中切换音色");
                                                finishReading(id);
                                            });
                                }
                                return;
                            }
                            if (reading == id && readingActive) speakTts(text, id);
                        });
    }

    private void speakTts(String text, int id) {
        if (tts == null || reading != id || !readingActive) return;
        tts.setOnUtteranceProgressListener(
                new UtteranceProgressListener() {
                    @Override
                    public void onStart(String utteranceId) {}

                    @Override
                    public void onDone(String utteranceId) {
                        if (utteranceId.equals("ds" + id)) {
                            a.ui.post(() -> finishReading(id));
                        }
                    }

                    @Override
                    public void onError(String utteranceId) {
                        if (utteranceId.equals("ds" + id)) {
                            a.ui.post(
                                    () -> {
                                        a.toast("系统朗读失败，可在设置中切换音色");
                                        finishReading(id);
                                    });
                        }
                    }
                });
        try {
            int result = tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "ds" + id);
            if (result == TextToSpeech.ERROR) {
                a.ui.post(
                        () -> {
                            a.toast("系统朗读启动失败，可在设置中切换音色");
                            finishReading(id);
                        });
            }
        } catch (Exception e) {
            a.ui.post(
                    () -> {
                        a.toast("系统朗读启动失败，可在设置中切换音色");
                        finishReading(id);
                    });
        }
    }

    private void readApi(DeepSeek api, String text, int voice, int id) {
        AudioTrack track = null;
        try {
            var c = api.post("/v1/tools/tts", "application/json", false);
            try (var out = c.getOutputStream()) {
                out.write(
                        obj(
                                        "text",
                                        text,
                                        "voice_id",
                                        voice == 0 ? "stella" : "tide",
                                        "format",
                                        "pcm",
                                        "filter_markdown",
                                        true)
                                .toString()
                                .getBytes("UTF-8"));
            }
            try (InputStream input = api.response(c)) {
                if (reading != id || !readingActive) return;
                // 先收完整段 PCM 再播放。边下边播会在网络抖动时反复欠载，听感就是杂音/断续；
                // 这里与鸿蒙 DeepSeekTts 一样，拿到整段后再交给播放器。
                ByteArrayOutputStream buffer = new ByteArrayOutputStream();
                byte[] data = new byte[32768];
                int n;
                while (reading == id && readingActive && (n = input.read(data)) != -1) {
                    buffer.write(data, 0, n);
                }
                if (reading != id || !readingActive) return;
                byte[] pcm = buffer.toByteArray();
                if ((pcm.length & 1) != 0) pcm = Arrays.copyOf(pcm, pcm.length - 1);
                if (pcm.length == 0) throw new IOException("TTS 返回空音频");
                Log.i("DSEasyTTS", "synth ok id=" + id + " bytes=" + pcm.length);
                // AudioTrack 直接播裸 PCM（24kHz 单声道 16bit）。用非阻塞写，避免停止朗读时卡在写调用里。
                AudioFormat format =
                        new AudioFormat.Builder()
                                .setSampleRate(24000)
                                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                                .build();
                int min =
                        AudioTrack.getMinBufferSize(
                                24000,
                                AudioFormat.CHANNEL_OUT_MONO,
                                AudioFormat.ENCODING_PCM_16BIT);
                int cap = Math.max(min * 2, 96000);
                AudioAttributes attrs =
                        new AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                .build();
                track =
                        new AudioTrack.Builder()
                                .setAudioAttributes(attrs)
                                .setAudioFormat(format)
                                .setBufferSizeInBytes(cap)
                                .setTransferMode(AudioTrack.MODE_STREAM)
                                .build();
                if (reading != id || !readingActive) return;
                player = track;
                track.play();
                Log.i("DSEasyTTS", "play id=" + id + " frames=" + (pcm.length / 2));
                int offset = 0;
                while (reading == id && readingActive && offset < pcm.length) {
                    int chunk = Math.min(16384, pcm.length - offset);
                    int written =
                            track.write(pcm, offset, chunk, AudioTrack.WRITE_NON_BLOCKING);
                    if (written < 0) throw new IOException("TTS 播放写入失败: " + written);
                    if (written == 0) {
                        try {
                            Thread.sleep(4);
                        } catch (InterruptedException e) {
                            Thread.currentThread().interrupt();
                            break;
                        }
                    } else {
                        offset += written;
                    }
                }
                if (reading == id && readingActive) {
                    long frames = pcm.length / 2L;
                    long deadline = System.currentTimeMillis() + frames / 24 + 8000;
                    while (reading == id
                            && readingActive
                            && System.currentTimeMillis() < deadline) {
                        if (track.getPlaybackHeadPosition() >= frames) break;
                        try {
                            Thread.sleep(20);
                        } catch (InterruptedException e) {
                            Thread.currentThread().interrupt();
                            break;
                        }
                    }
                    // getPlaybackHeadPosition 走到尾帧时，硬件缓冲里可能还有几十毫秒，稍等再收。
                    try {
                        Thread.sleep(60);
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                    }
                    track.stop();
                }
            }
        } catch (Exception e) {
            if (reading == id && readingActive) {
                Log.w("DSEasyTTS", "play failed id=" + id, e);
                a.ui.post(() -> a.toast("朗读失败，可在设置中切换系统朗读"));
            }
        } finally {
            if (track != null) track.release();
            if (reading == id) a.ui.post(() -> finishReading(id));
        }
    }

    void stopReading() {
        boolean was = readingActive;
        Log.i("DSEasyTTS", "stop reading=" + reading + " active=" + readingActive);
        ReaderListener owner = activeOwner;
        activeOwner = null;
        readingActive = false;
        reading++;
        if (tts != null) tts.stop();
        if (speech != null) speech.cancel();
        speech = null;
        try {
            if (player != null) player.pause();
        } catch (Exception ignored) {
        }
        player = null;
        if (was) {
            if (owner != null) owner.onReading(false);
            if (stateListener != null) stateListener.onReading(false);
        }
    }

    void release() {
        cancel();
        stopReading();
        if (tts != null) tts.shutdown();
    }
}
