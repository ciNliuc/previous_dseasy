import { util } from '@kit.ArkTS';
import { FeatureCard } from '../model/FeatureCard';

// TavernCardImport：导入酒馆（SillyTavern）角色卡——PNG 卡设定以 base64 JSON 塞在 tEXt 块（ccv3/chara），或直接读 JSON，归一化成 FeatureCard。

export class TavernImportResult {
  ok: boolean = false;
  error: string = '';
  card: FeatureCard = new FeatureCard();
}

export class TavernCardImport {
  private static readonly PNG_SIG: number[] = [137, 80, 78, 71, 13, 10, 26, 10];

  static fromBytes(bytes: Uint8Array, fileName: string): TavernImportResult {
    const r = new TavernImportResult();
    try {
      if (TavernCardImport.isPng(bytes)) {
        const json = TavernCardImport.pngCardJson(bytes);
        if (json.length === 0) {
          r.error = '这张 PNG 里没有角色卡数据（缺少 ccv3 / chara 块）';
          return r;
        }
        return TavernCardImport.fromJsonText(json, 'tavern-png', fileName);
      }
      const text = new util.TextDecoder('utf-8').decodeToString(bytes);
      return TavernCardImport.fromJsonText(text, 'tavern-json', fileName);
    } catch (e) {
      r.error = `解析失败：${e}`;
      return r;
    }
  }

  static fromJsonText(text: string, source: string, fileName: string): TavernImportResult {
    const r = new TavernImportResult();
    try {
      const raw = JSON.parse(text) as Record<string, Object>;
      const hasWrapper = raw['spec'] !== undefined && raw['data'] !== undefined;
      const d = hasWrapper ? (raw['data'] as Record<string, Object>) : raw;

      const card = new FeatureCard();
      card.id = `tavern_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
      card.kind = 'role';
      card.source = source;
      card.name = TavernCardImport.str(d, 'name', TavernCardImport.baseName(fileName));
      card.description = TavernCardImport.str(d, 'description', '');
      card.personality = TavernCardImport.str(d, 'personality', '');
      card.scenario = TavernCardImport.str(d, 'scenario', '');
      card.firstMes = TavernCardImport.str(d, 'first_mes', '');
      card.mesExample = TavernCardImport.str(d, 'mes_example', '');
      card.tags = TavernCardImport.tagsOf(d);
      const sys = TavernCardImport.str(d, 'system_prompt', '').trim();
      const post = TavernCardImport.str(d, 'post_history_instructions', '').trim();
      card.systemOverride = [sys, post].filter((x: string): boolean => x.length > 0).join('\n\n');
      card.prompt = '';

      if (card.name.trim().length === 0) {
        card.name = '未命名角色卡';
      }
      if (!card.hasTavernFields()) {
        r.error = '卡里没有任何可用的角色内容';
        return r;
      }
      r.ok = true;
      r.card = card;
      return r;
    } catch (e) {
      r.error = `不是合法的角色卡 JSON：${e}`;
      return r;
    }
  }

  // ---------- PNG 解析 ----------

  private static isPng(bytes: Uint8Array): boolean {
    if (bytes.length < 8) {
      return false;
    }
    for (let i = 0; i < 8; i++) {
      if (bytes[i] !== TavernCardImport.PNG_SIG[i]) {
        return false;
      }
    }
    return true;
  }

  // PNG 块布局：4 字节长度（大端）+ 4 字节类型 + 数据 + 4 字节 CRC；tEXt 数据是「关键字\0正文」，正文是 base64 的 JSON。
  private static pngCardJson(bytes: Uint8Array): string {
    let pos = 8;
    let chara = '';
    let ccv3 = '';
    while (pos + 8 <= bytes.length) {
      const len = TavernCardImport.u32(bytes, pos);
      const type = String.fromCharCode(bytes[pos + 4], bytes[pos + 5], bytes[pos + 6], bytes[pos + 7]);
      const dataStart = pos + 8;
      if (type === 'tEXt' && len > 0 && dataStart + len <= bytes.length) {
        let sep = dataStart;
        while (sep < dataStart + len && bytes[sep] !== 0) {
          sep++;
        }
        const key = String.fromCharCode(...bytes.subarray(dataStart, sep));
        const text = String.fromCharCode(...bytes.subarray(sep + 1, dataStart + len));
        if (key === 'ccv3') {
          ccv3 = text;
        } else if (key === 'chara') {
          chara = text;
        }
      }
      pos = dataStart + len + 4;
      if (type === 'IEND') {
        break;
      }
    }
    const picked = ccv3.length > 0 ? ccv3 : chara;
    if (picked.length === 0) {
      return '';
    }
    try {
      const decoded = new util.Base64Helper().decodeSync(picked.trim());
      return new util.TextDecoder('utf-8').decodeToString(decoded);
    } catch (e) {
      console.warn(`知星轨 酒馆卡 base64 解码失败: ${e}`);
      return '';
    }
  }

  private static u32(b: Uint8Array, p: number): number {
    return ((b[p] << 24) >>> 0) + (b[p + 1] << 16) + (b[p + 2] << 8) + b[p + 3];
  }

  // ---------- 小工具 ----------

  private static str(d: Record<string, Object>, key: string, fallback: string): string {
    const v = d[key];
    return typeof v === 'string' ? (v as string) : fallback;
  }

  private static tagsOf(d: Record<string, Object>): string {
    const v = d['tags'];
    if (v === undefined || v === null) {
      return '';
    }
    if (typeof v === 'string') {
      return v as string;
    }
    if (Array.isArray(v)) {
      const arr = v as Object[];
      const out: string[] = [];
      for (const t of arr) {
        if (typeof t === 'string') {
          out.push(t as string);
        }
      }
      return out.join(', ');
    }
    return '';
  }

  private static baseName(fileName: string): string {
    const dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
  }
}
