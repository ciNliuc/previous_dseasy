import { promptAction, router } from '@kit.ArkUI';
import { picker } from '@kit.CoreFileKit';
import { Context } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { TavernCardImport, TavernImportResult } from '../common/TavernCardImport';
import { Colors } from '../common/Theme';
import { PresetPrompt } from '../common/PresetPrompt';
import { FeatureCard } from '../model/FeatureCard';
import { Store } from '../service/Store';

// 预填提示词页：三级结构（分类 → 特征卡 → 独立编辑），只管理系统提示词与卡片内容；选哪张卡由每个对话独立决定。
@Entry
@Component
struct PresetPromptPage {
  @State systemText: string = '';
  @State cards: FeatureCard[] = [];
  @State thinkingExpanded: boolean = false;
  @State roleExpanded: boolean = false;
  // 空串为一级页；system / thinking / role 为三级编辑页
  @State editorKind: string = '';
  @State editingCardId: string = '';
  @State editorName: string = '';
  @State editorPrompt: string = '';
  @State editorDesc: string = '';
  @State editorPersonality: string = '';
  @State editorScenario: string = '';
  @State editorFirstMes: string = '';
  @State editorExample: string = '';
  @State editorSystemOverride: string = '';
  @State editorTags: string = '';
  @StorageLink('isDark') isDark: boolean = false;
  @State swipeStartX: number = 0;
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;

  aboutToAppear(): void {
    const savedSystem = Store.presetPrompt;
    this.systemText = savedSystem.length > 0 ? savedSystem : PresetPrompt.defaultText();
    this.cards = Store.loadFeatureCards();
  }

  private cardsFor(kind: string): FeatureCard[] {
    return this.cards.filter((card: FeatureCard): boolean => card.kind === kind);
  }

  private pageTitle(): string {
    if (this.editorKind === 'system') {
      return '系统提示词';
    }
    if (this.editorKind === 'thinking') {
      return '编辑思考提示词';
    }
    if (this.editorKind === 'role') {
      return '编辑角色卡';
    }
    return '预填提示词';
  }

  private openSystem(): void {
    this.editorKind = 'system';
    this.editingCardId = '';
    this.editorName = '';
    this.editorPrompt = this.systemText;
  }

  private openCard(card: FeatureCard): void {
    this.editorKind = card.kind;
    this.editingCardId = card.id;
    this.editorName = card.name;
    this.editorPrompt = card.prompt;
    this.editorDesc = card.description;
    this.editorPersonality = card.personality;
    this.editorScenario = card.scenario;
    this.editorFirstMes = card.firstMes;
    this.editorExample = card.mesExample;
    this.editorSystemOverride = card.systemOverride;
    this.editorTags = card.tags;
  }

  private addCard(kind: string): void {
    this.editorKind = kind;
    this.editingCardId = `feature_${Date.now()}`;
    this.editorName = kind === 'role' ? '新角色卡' : '新思考提示词';
    this.editorPrompt = '';
    this.editorDesc = '';
    this.editorPersonality = '';
    this.editorScenario = '';
    this.editorFirstMes = '';
    this.editorExample = '';
    this.editorSystemOverride = '';
    this.editorTags = '';
  }

  private closeEditor(): void {
    this.editorKind = '';
    this.editingCardId = '';
    this.editorName = '';
    this.editorPrompt = '';
  }

  private goBack(): void {
    if (this.editorKind.length > 0) {
      this.closeEditor();
    } else {
      router.back();
    }
  }

  onBackPress(): boolean {
    if (this.editorKind.length > 0) {
      this.closeEditor();
      return true;
    }
    return false;
  }

  private saveEditor(): void {
    const prompt = this.editorPrompt.trim();
    if (this.editorKind === 'system') {
      if (prompt.length === 0) {
        promptAction.showToast({ message: '系统提示词不能为空' });
        return;
      }
      this.systemText = prompt;
      Store.presetPrompt = prompt;
      promptAction.showToast({ message: '系统提示词已保存' });
      this.closeEditor();
      return;
    }

    const name = this.editorName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: '请填写特征卡名称' });
      return;
    }
    let saved: FeatureCard;
    if (this.editorKind === 'role') {
      const hasBody = this.editorDesc.trim().length > 0 || this.editorPrompt.trim().length > 0
        || this.editorScenario.trim().length > 0 || this.editorSystemOverride.trim().length > 0;
      if (!hasBody) {
        promptAction.showToast({ message: '至少填写「角色描述」或「补充指令」' });
        return;
      }
      saved = new FeatureCard();
      saved.id = this.editingCardId;
      saved.kind = 'role';
      saved.name = name;
      saved.description = this.editorDesc.trim();
      saved.personality = this.editorPersonality.trim();
      saved.scenario = this.editorScenario.trim();
      saved.firstMes = this.editorFirstMes.trim();
      saved.mesExample = this.editorExample.trim();
      saved.systemOverride = this.editorSystemOverride.trim();
      saved.tags = this.editorTags.trim();
      saved.prompt = this.editorPrompt.trim();
      const old = this.cards.find((c: FeatureCard): boolean => c.id === saved.id);
      saved.source = old !== undefined ? old.source : '';
    } else {
      if (prompt.length === 0) {
        promptAction.showToast({ message: '请填写提示词内容' });
        return;
      }
      saved = FeatureCard.create(this.editingCardId, this.editorKind, name, prompt);
    }
    const next = this.cards.slice();
    let found = false;
    for (let i = 0; i < next.length; i++) {
      if (next[i].id === saved.id) {
        next[i] = saved;
        found = true;
        break;
      }
    }
    if (!found) {
      next.push(saved);
    }
    this.cards = next;
    Store.saveFeatureCards(next);
    promptAction.showToast({ message: '特征卡已保存，下次对话生效' });
    this.closeEditor();
  }

  private restoreEditorDefault(): void {
    if (this.editorKind === 'system') {
      this.editorPrompt = PresetPrompt.defaultText();
    } else if (this.editorKind === 'role') {
      this.editorName = '默认角色卡';
      this.editorPrompt = '';
      this.editorDesc = PresetPrompt.defaultRoleCardText();
      this.editorPersonality = '';
      this.editorScenario = '';
      this.editorFirstMes = '';
      this.editorExample = '';
      this.editorSystemOverride = '';
      this.editorTags = '';
    } else {
      this.editorName = '默认思考提示词';
      this.editorPrompt = PresetPrompt.defaultThinkingText();
    }
    promptAction.showToast({ message: '已恢复当前项默认草稿，记得保存' });
  }

  /** 导入酒馆卡：PNG 或 .json，解析在本机完成、不上传 */
  private async importTavernCard(): Promise<void> {
    try {
      const ctx = getContext(this) as Context;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['图片(.png)|.png', '角色卡(.json)|.json'];
      const viewPicker = new picker.DocumentViewPicker(ctx);
      const uris = await viewPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      const uri = uris[0];
      const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const size = fileIo.statSync(file.fd).size;
      const buf = new ArrayBuffer(size);
      fileIo.readSync(file.fd, buf);
      fileIo.closeSync(file);
      const bytes = new Uint8Array(buf);
      const name = uri.substring(uri.lastIndexOf('/') + 1);
      const res: TavernImportResult = TavernCardImport.fromBytes(bytes, name);
      if (!res.ok) {
        promptAction.showToast({ message: res.error });
        return;
      }
      // 导入卡直接进列表，不自动启用（避免打断当前对话）
      const next = this.cards.slice();
      next.push(res.card);
      this.cards = next;
      Store.saveFeatureCards(next);
      this.roleExpanded = true;
      console.info(`知星轨 酒馆卡 导入成功 name=${res.card.name} 来源=${res.card.source}`);
      promptAction.showToast({ message: `已导入「${res.card.name}」` });
    } catch (e) {
      promptAction.showToast({ message: `导入失败：${e}` });
    }
  }

  @Builder
  topBar() {
    Row() {
      Stack() {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(18)
          .fontColor([Colors.textPrimary()])
      }
      .id('promptBack')
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(Colors.glassChip())
      .border({ width: 0.6, color: Colors.floatEdge() })
      .shadow({ radius: 8, color: Colors.glassShadow(), offsetY: 2 })
      .clickEffect({ level: ClickEffectLevel.LIGHT })
      .onClick(() => {
        this.goBack();
      })
      Text(this.pageTitle())
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor(Colors.textPrimary())
        .layoutWeight(1)
        .textAlign(TextAlign.Center)
      Text('').width(48)
    }
    .width('100%')
    .margin({ top: this.statusBarH + 8, bottom: 8 })
  }

  @Builder
  categoryHeader(title: string, note: string, kind: string, expanded: boolean) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(Colors.textPrimary())
      Text(note)
        .fontSize(11)
        .fontColor(kind === 'system' ? Colors.brand() : Colors.textSecondary())
      if (kind !== 'system') {
        Text(`${this.cardsFor(kind).length} 张`)
          .fontSize(11)
          .fontColor(Colors.placeholder())
      }
      SymbolGlyph($r('sys.symbol.chevron_down'))
        .fontSize(13)
        .fontColor([Colors.placeholder()])
        .rotate({ angle: kind === 'system' ? 270 : expanded ? 180 : 0 })
    }
    .id(`${kind}SectionHeader`)
    .width('100%')
    .height(56)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      if (kind === 'system') {
        this.openSystem();
      } else if (kind === 'thinking') {
        this.thinkingExpanded = !this.thinkingExpanded;
      } else {
        this.roleExpanded = !this.roleExpanded;
      }
    })
  }

  @Builder
  featureCardRow(card: FeatureCard) {
    Row() {
      Row({ space: 6 }) {
        Text(card.name.length > 0 ? card.name : '未命名特征卡')
          .id(`featureName_${card.id}`)
          .fontSize(15)
          .fontColor(Colors.textPrimary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(18)
          .fontColor([Colors.placeholder()])
      }
      .id(`featureCard_${card.id}`)
      .layoutWeight(1)
      .height(46)
      .onClick(() => {
        this.openCard(card);
      })
    }
    .width('100%')
    .padding({ left: 4 })
    .border({ width: { bottom: 0.5 }, color: Colors.divider() })
  }

  @Builder
  featureCategory(kind: string) {
    Column() {
      this.categoryHeader(kind === 'thinking' ? '思考提示词' : '角色卡', '特征卡 · 可选', kind,
        kind === 'thinking' ? this.thinkingExpanded : this.roleExpanded)
      if (kind === 'thinking' ? this.thinkingExpanded : this.roleExpanded) {
        Column() {
          if (this.cardsFor(kind).length === 0) {
            Text('还没有特征卡，请先新增一张。')
              .id(`featureEmpty_${kind}`)
              .fontSize(13)
              .fontColor(Colors.textSecondary())
              .width('100%')
              .padding({ top: 8, bottom: 12 })
          }
          ForEach(this.cardsFor(kind), (card: FeatureCard) => {
            this.featureCardRow(card)
          }, (card: FeatureCard) => card.id)

          Button(`＋ 新增${kind === 'thinking' ? '思考提示词' : '角色卡'}`)
            .id(`addFeature_${kind}`)
            .fontSize(14)
            .fontColor(Colors.brand())
            .backgroundColor(Colors.chipBg())
            .borderRadius(12)
            .width('100%')
            .height(42)
            .margin({ top: 12, bottom: kind === 'role' ? 8 : 14 })
            .onClick(() => {
              this.addCard(kind);
            })

          // 酒馆卡导入：只对角色卡提供（思考提示词没有对应的酒馆格式）
          if (kind === 'role') {
            Button('↓ 导入酒馆角色卡（PNG / JSON）')
              .id('importTavernCard')
              .fontSize(14)
              .fontColor(Colors.textPrimary())
              .backgroundColor(Color.Transparent)
              .border({ width: 1, color: Colors.border() })
              .borderRadius(12)
              .width('100%')
              .height(42)
              .margin({ bottom: 14 })
              .onClick(() => {
                this.importTavernCard();
              })
          }
        }
        .id(`featureList_${kind}`)
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14 })
    .margin({ bottom: 20 })
    .borderRadius(16)
    .backgroundColor(Colors.glassTintThick())
    .backgroundBlurStyle(Colors.glassBlurThick(), {
      colorMode: Colors.glassColorMode(),
      adaptiveColor: AdaptiveColor.DEFAULT
    })
    .backgroundEffect({
      radius: Colors.glassRadiusThick(),
      saturation: Colors.glassSaturation(),
      brightness: Colors.glassBrightness()
    })
    .border({ width: Colors.glassEdgeWidth(), color: Colors.glassEdge() })
    .shadow({ radius: 16, color: Colors.glassShadow(), offsetY: 4 })
  }

  @Builder
  categoryPage() {
    Scroll() {
      Column() {
        Text('系统提示词每次请求都会携带。这里只创建和管理思考提示词、角色卡；具体使用哪张，由每个对话独立选择。')
          .fontSize(13)
          .fontColor(Colors.textSecondary())
          .lineHeight(19)
          .width('100%')
          .padding({ bottom: 14 })

        Column() {
          this.categoryHeader('系统提示词', '必填', 'system', false)
        }
        .width('100%')
        .padding({ left: 14, right: 14 })
        .margin({ bottom: 12 })
        .borderRadius(16)
        .backgroundColor(Colors.glassTintThick())
        .backgroundBlurStyle(Colors.glassBlurThick(), {
          colorMode: Colors.glassColorMode(),
          adaptiveColor: AdaptiveColor.DEFAULT
        })
        .backgroundEffect({
          radius: Colors.glassRadiusThick(),
          saturation: Colors.glassSaturation(),
          brightness: Colors.glassBrightness()
        })
        .border({ width: Colors.glassEdgeWidth(), color: Colors.glassEdge() })
        .shadow({ radius: 16, color: Colors.glassShadow(), offsetY: 4 })

        this.featureCategory('thinking')
        this.featureCategory('role')

        Text('日期、地区等环境信息仍由程序自动提供；名称和正文需在编辑页内保存，选卡结果随会话保存。')
          .fontSize(12)
          .fontColor(Colors.placeholder())
          .lineHeight(18)
          .width('100%')
          .padding({ left: 4, right: 4, top: 2, bottom: 16 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })
    }
    .layoutWeight(1)
    .width('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  tavernField(label: string, hint: string, value: string, height: number, onInput: (v: string) => void) {
    Column({ space: 6 }) {
      Text(label)
        .fontSize(13)
        .fontColor(Colors.textSecondary())
        .width('100%')
      TextArea({ text: value, placeholder: hint })
        .fontSize(15)
        .fontColor(Colors.textPrimary())
        .placeholderColor(Colors.placeholder())
        .backgroundColor(Colors.glassTintThick())
        .border({ width: 0.5, color: Colors.border() })
        .borderRadius(12)
        .padding(12)
        .height(height)
        .width('100%')
        .onChange((v: string) => {
          onInput(v);
        })
    }
    .width('100%')
  }

  @Builder
  tavernEditor() {
    Column({ space: 14 }) {
      this.tavernField('角色描述 · 人设', '这个人是谁、什么身份、说话方式如何',
        this.editorDesc, 160, (v: string): void => {
          this.editorDesc = v;
        })
      this.tavernField('性格', '几个词即可，例如：冷静、嘴硬心软、爱用反问',
        this.editorPersonality, 72, (v: string): void => {
          this.editorPersonality = v;
        })
      this.tavernField('场景 / 世界观', '对话发生在哪、有什么前提',
        this.editorScenario, 100, (v: string): void => {
          this.editorScenario = v;
        })
      this.tavernField('开场白（可选）', '这段只作素材保存，暂不自动插入对话',
        this.editorFirstMes, 100, (v: string): void => {
          this.editorFirstMes = v;
        })
      this.tavernField('对话示例（可选）', '几轮示范对话，教模型这个角色怎么说话',
        this.editorExample, 140, (v: string) => {
          this.editorExample = v;
        })
      this.tavernField('补充指令（可选）', '这张卡自己的额外规则，会接在系统提示词里',
        this.editorSystemOverride, 110, (v: string) => {
          this.editorSystemOverride = v;
        })
      Column({ space: 6 }) {
        Text('标签（可选）')
          .fontSize(13)
          .fontColor(Colors.textSecondary())
          .width('100%')
        TextInput({ text: this.editorTags, placeholder: '用逗号分隔，例如：科幻, 悬疑' })
          .fontSize(15)
          .fontColor(Colors.textPrimary())
          .placeholderColor(Colors.placeholder())
          .backgroundColor(Colors.glassTintThick())
          .border({ width: 0.5, color: Colors.border() })
          .borderRadius(12)
          .height(48)
          .width('100%')
          .onChange((v: string) => {
            this.editorTags = v;
          })
      }
      .width('100%')
      if (this.editorPrompt.trim().length > 0) {
        this.tavernField('旧版正文（保留）', '', this.editorPrompt, 90, (v: string) => {
          this.editorPrompt = v;
        })
      }
      Text('保存后，在侧栏底部提示词入口为每个对话单独选用。')
        .fontSize(12)
        .fontColor(Colors.textSecondary())
        .lineHeight(18)
        .width('100%')
    }
    .width('100%')
  }

  @Builder
  editorPage() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.editorKind !== 'system') {
          Text('特征卡名称')
            .fontSize(13)
            .fontColor(Colors.textSecondary())
            .width('100%')
          TextInput({ text: this.editorName, placeholder: '请输入特征卡名称' })
            .id('editorNameInput')
            .fontSize(15)
            .fontColor(Colors.textPrimary())
            .placeholderColor(Colors.placeholder())
            .backgroundColor(Colors.glassTintThick())
            .border({ width: 0.5, color: Colors.border() })
            .borderRadius(12)
            .height(48)
            .width('100%')
            .onChange((v: string) => {
              this.editorName = v;
            })
        }

        if (this.editorKind === 'role') {
          this.tavernEditor()
        } else {
          Text(this.editorKind === 'system' ? '系统提示词内容' : '提示词内容')
            .fontSize(13)
            .fontColor(Colors.textSecondary())
            .width('100%')
          TextArea({ text: this.editorPrompt, placeholder: '请输入提示词内容' })
            .id('editorPromptInput')
            .fontSize(15)
            .fontColor(Colors.textPrimary())
            .placeholderColor(Colors.placeholder())
            .backgroundColor(Colors.glassTintThick())
            .border({ width: 0.5, color: Colors.border() })
            .borderRadius(12)
            .padding(12)
            .height(320)
            .width('100%')
            .onChange((v: string) => {
              this.editorPrompt = v;
            })
          Text(this.editorKind === 'system' ? '定义助手身份与长期规则，不能为空。' : '保存后可在对话中选用；每个对话最多选择一张思考提示词或角色卡。')
            .fontSize(12)
            .fontColor(Colors.textSecondary())
            .lineHeight(18)
            .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 16 })
    }
    .layoutWeight(1)
    .width('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)

    Row({ space: 12 }) {
      Button('恢复默认')
        .id('editorRestoreDefault')
        .fontSize(15)
        .fontColor(Colors.textPrimary())
        .backgroundColor(Colors.glassChip())
        .border({ width: 0.5, color: Colors.floatEdge() })
        .borderRadius(12)
        .layoutWeight(1)
        .height(44)
        .onClick(() => {
          this.restoreEditorDefault();
        })
      Button('保存')
        .id('editorSave')
        .fontSize(15)
        .fontColor('#FFFFFF')
        .backgroundColor(Colors.brand())
        .borderRadius(12)
        .layoutWeight(1)
        .height(44)
        .onClick(() => {
          this.saveEditor();
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 16 + this.navBarH })
  }

  build() {
    Column() {
      this.topBar()
      if (this.editorKind.length === 0) {
        this.categoryPage()
      } else {
        this.editorPage()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.pageBg())
    // 坑：路由页收不到系统侧滑返回（PanGesture 也不触发），用 onTouch 自算：按下记点、抬手横移超 80vp 返回
    .onTouch((event: TouchEvent) => {
      if (event.touches.length === 0) {
        return;
      }
      if (event.type === TouchType.Down) {
        this.swipeStartX = event.touches[0].x;
      } else if (event.type === TouchType.Up) {
        const dx = event.changedTouches[0].x - this.swipeStartX;
        if (dx > 80) {
          this.goBack();
        }
      }
    })
  }
}
