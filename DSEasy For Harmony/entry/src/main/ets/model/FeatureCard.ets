// FeatureCard：可持久化的预填特征卡——thinking 只用 prompt 一段，role 按酒馆字段拆开存；字段可空，compose() 只拼非空段。
export class FeatureCard {
  id: string = '';
  kind: string = 'thinking';
  name: string = '';
  prompt: string = '';

  // ---------- 以下字段只对角色卡有意义（酒馆卡字段的对应物） ----------
  description: string = '';
  personality: string = '';
  scenario: string = '';
  firstMes: string = '';
  mesExample: string = '';
  systemOverride: string = '';
  tags: string = '';
  source: string = '';

  static create(id: string, kind: string, name: string, prompt: string): FeatureCard {
    const card = new FeatureCard();
    card.id = id;
    card.kind = kind === 'role' ? 'role' : 'thinking';
    card.name = name;
    card.prompt = prompt;
    return card;
  }

  // 坑：JSON.parse 出来是纯对象、没有 compose()，直接发送会抛 undefined is not a function。
  static fromPlain(o: FeatureCard): FeatureCard {
    const card = new FeatureCard();
    card.id = o.id ?? '';
    card.kind = o.kind === 'role' ? 'role' : 'thinking';
    card.name = o.name ?? '';
    card.prompt = o.prompt ?? '';
    card.description = o.description ?? '';
    card.personality = o.personality ?? '';
    card.scenario = o.scenario ?? '';
    card.firstMes = o.firstMes ?? '';
    card.mesExample = o.mesExample ?? '';
    card.systemOverride = o.systemOverride ?? '';
    card.tags = o.tags ?? '';
    card.source = o.source ?? '';
    return card;
  }

  hasTavernFields(): boolean {
    return this.description.trim().length > 0 || this.personality.trim().length > 0
      || this.scenario.trim().length > 0 || this.mesExample.trim().length > 0
      || this.systemOverride.trim().length > 0 || this.firstMes.trim().length > 0;
  }

  compose(): string {
    if (!this.hasTavernFields()) {
      return this.prompt.trim();
    }
    const parts: string[] = [];
    const push = (label: string, text: string): void => {
      const t = text.trim();
      if (t.length > 0) {
        parts.push(`${label}：\n${t}`);
      }
    };
    push('角色描述', this.description);
    push('性格', this.personality);
    push('场景', this.scenario);
    push('对话示例', this.mesExample);
    push('角色指令', this.systemOverride);
    return parts.join('\n\n');
  }

  summary(): string {
    const text = this.hasTavernFields() ? this.description : this.prompt;
    const flat = text.replace(/\s+/g, ' ').trim();
    return flat.length > 40 ? `${flat.substring(0, 40)}…` : flat;
  }
}
