// PresetPrompt：预填提示词组装——系统提示词必填，可额外启用一张思考/角色卡；日期等动态信息由 latest_reminder 每轮生成。
import { Store } from '../service/Store';

export class PresetPrompt {
  // 坑：旧 preset_prompt 键继续保存系统提示词，升级不丢用户内容。
  static defaultText(): string {
    return '你是 DSeasy，由 DeepSeek v4.1 Flash 模型驱动；底层模型由深度求索公司研发。让复杂问题更简单：回答准确清晰，默认使用用户语言，适度使用 Markdown；不确定时如实说明，不编造来源或结论。';
  }

  static defaultThinkingText(): string {
    return '回答前先明确用户目标、约束和关键事实；复杂问题先梳理解决路径，再给出结论与依据。优先保证准确、清晰和可验证，不展示或虚构内部思维链；信息不足时说明假设或提出必要问题。';
  }

  static defaultRoleCardText(): string {
    return '你是一位耐心、专业、表达简洁的通用助手。尊重用户目标，不替用户臆造需求；回答先解决核心问题，再补充必要背景。面对不同观点保持中立，对不确定的信息如实说明。';
  }

  // 坑：cardId 必须由调用方从当前 ChatSession 传入，不读全局启用项；空串 = 只有系统提示词。
  static buildFor(hint: string, cardId: string): string {
    const custom = Store.presetPrompt.trim();
    let result = custom.length > 0 ? custom : PresetPrompt.defaultText();
    if (cardId.length > 0) {
      const cards = Store.loadFeatureCards();
      for (const card of cards) {
        if (card.id === cardId) {
          const body = card.compose().trim();
          if (body.length > 0) {
            result += `\n\n${body}`;
          }
          break;
        }
      }
    }
    return result + (hint.length > 0 ? `\n${hint}` : '');
  }

}
