# DeepSeek API 适配

本章以 [DeepSeek 首次调用](https://api-docs.deepseek.com/zh-cn/)和 [Chat Completions API](https://api-docs.deepseek.com/zh-cn/api/create-chat-completion/) 为基准。仅宿主适配器负责模型请求、认证、流式解析和重试。插件不接触 API Key，也不指定模型地址。

## 从工具定义到模型请求

以 [计数工具](examples/count.json)为例。只投影当前作用域允许的工具。界面文案、插件显示名、配置和可见位置均不写入系统提示词。没有可用工具就省略 `tools`，避免改变原有多轮对话语义。

```text
POST https://api.deepseek.com/chat/completions
Authorization: Bearer <由宿主注入>
Content-Type: application/json
```

```json
{
  "model": "deepseek-flash",
  "thinking": {"type": "enabled"},
  "reasoning_effort": "high",
  "stream": false,
  "messages": [{"role": "user", "content": "请计算「你好🌱」的码点数。"}],
  "tools": [{
    "type": "function",
    "function": {
      "name": "example_count",
      "description": "计算给定文本的 Unicode 码点数。",
      "parameters": {
        "type": "object",
        "properties": {"text": {"type": "string", "description": "待计数的文本"}},
        "required": ["text"]
      }
    }
  }]
}
```

这是请求示例，未发起真实调用。`deepseek-flash` 和思考强度为本项目选型。关闭思考时显式发送 `thinking.type=disabled` 并省略强度。移动端参数检查独立于模型是否遵循 Schema。

## 一轮工具调用

1. 保存返回的完整 assistant 消息。对每个 `tool_calls` 条目取出供应商 ID 和函数名。解析 `function.arguments` JSON 字符串，拒绝额外字段、无效类型及不在当前工具集内的名称。
2. 为每条调用分配本地 `callId`。用独立映射保存上游 ID、原始顺序和会话归属。宿主执行[分派检查](calls.md)，任何模型输出都不能充当授权。
3. 若继续请求，在原 assistant 消息后逐条追加对应的 tool 消息。即使某项被拒绝，也要提供安全的失败文本，不能漏配、复用 ID 或在中间插入其他角色。配对不完整时中止该轮。整轮取消时停止续调，不留下孤立调用进入下轮。
4. 只使用通过策略检查的 `content` 投影。下例的 `provider_7` 是假定上游 ID，与本地 `call_a` 不同。外层消息由适配器添加。

```json
{"role":"tool","tool_call_id":"provider_7","content":"3"}
```

具体配对规则见 [Tool Calls](https://api-docs.deepseek.com/zh-cn/guides/tool_calls/)。按[思考模式](https://api-docs.deepseek.com/zh-cn/guides/thinking_mode/)的当前要求，携带 `tools` 时回传历史中已有的 `reasoning_content`，未携带时无需回传。适配器私有上下文独立管理，禁止传给插件、写入诊断日志或用缺失内容拼造历史。

## 流式处理

启用 `stream` 后，先按 UTF-8 和 SSE 事件边界重组，再按响应、选择项及工具索引拼接参数片段。收到完整调用且流正常结束后才解析分派，半段 JSON 不得触发工具。Chat Completions 以 `data: [DONE]` 结束。收到截断、异常结束、重复上游 ID 或取消时丢弃未完成调用。禁止把正文里的伪工具标记直接交给运行时。

## 其他协议与错误

[Anthropic 兼容接口](https://api-docs.deepseek.com/zh-cn/guides/anthropic_api/)使用独立适配器。消息块、终止条件和上游服务端工具分别处理。服务端已执行的工具不得再次触发本地执行。独立搜图、对话内主动配图、模型工具授权互不隐式开启。

按[官方错误码](https://api-docs.deepseek.com/zh-cn/quick_start/error_codes/)处理上游故障。认证或余额错误由宿主提示，参数错误回查适配器，限流和服务繁忙仅在安全可重试、有剩余预算且未取消时有限退避。禁止自动重放执行状态不明的工具或重复计费请求。每轮需要显式的时间、调用次数和费用预算，耗尽后停止并提示用户。
