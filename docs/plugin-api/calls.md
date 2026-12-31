# 调用与错误

本章定义手机运行时内部可跨平台验证的 JSON 边界，未规定 HTTP 路由或进程间传输。宿主自行构造调用，插件不能凭一段 JSON 获得权限。

## Tool 定义

[计数工具](examples/count.json)采用 [DSH 工具定义](https://deepseek-harness.github.io/deepseek-harness/develop/basic/tool)的有限子集。`parameters` 在这里是字段字典。转换成模型使用的 JSON Schema 由适配器完成。

| 字段 | 规则 |
| --- | --- |
| name | 匹配 `^[a-z][a-z0-9_]{0,63}$`，同一目录唯一。建议加发布方前缀。保留 `run_code` |
| description | 1–256 个码点，描述用途、输入范围与副作用。视为将发送给模型的公开文本 |
| parameters | 最多 16 个字段，字段名规则同 name。每项必须有 `type`、布尔 `required` 和 1–256 个码点的 `description` |
| output.schema | `{ "type": "integer" }` 等单一类型。返回值须与声明一致 |

仅支持 `string`、`boolean`、`integer`、`number`。数字按有限双精度处理，解码为整数时绝对值上限为 9007199254740991，超大标识符请作为字符串传递。省略可选字段与显式传入 null 不等价。0.1 禁止显式 null 参数、类型强转及额外字段。

有工具时必须同时声明 `tools.register` 权限与 `tools` 服务依赖。无工具时禁止这两项。实现由宿主绑定 `execute(args, exec)` 和 `output.render(args, value)`。前者返回规范值，后者投影为可公开给模型的文本。执行上下文提供取消信号。界面动作不能由模型按名称直接调用。

## Invocation

[调用结构](schemas/call.schema.json) · [工具调用](examples/call.json) · [打开页面](examples/open.json)

```json
{
  "apiVersion": "0.1",
  "callId": "call_a",
  "kind": "tool",
  "name": "example_count",
  "arguments": { "text": "你好🌱" }
}
```

- `callId` 由宿主分配，1–128 位英文字母、数字、下划线或短横线，同一运行实例内不复用。供应商调用 ID 与本地 ID 由适配器映射。
- `kind=tool` 使用已注册的工具名和解析后的对象。`kind=action` 使用完整动作引用和空对象 `{}`。点击来源、目标会话、原始附件和授权信息不接受调用者传入。
- 同一实例、同一 ID 的重复提交不得再次执行。相同内容复用进行中任务或已确认结果，内容不一致则拒绝并记录冲突。进程恢复时不得将未知执行状态解释为未执行。

## 上游结果转换

[计数工具适配示例](examples/adapter.cjs)演示纯计算工具的映射。实测基线 DSH 的该工具接受多余字段，移动入口必须提前拦截。上游错误可能只有说明文本。通过可信的策略拒绝记录、取消状态与结构化错误码归类，禁止按文本猜测拒绝原因或直接传播上游异常。未识别的执行故障映射为 INTERNAL。示例仅覆盖计数用例，宿主另行实现预算、撤权和并发控制。

## 分派顺序

1. 检查版本、结构、调用者来源和当前作用域可见的定义，按声明严格校验参数，绑定实例代次与原始任务。
2. 执行允许、拒绝或询问策略。审批绑定到本次调用和已校验参数。批准后再次检查激活状态、撤权、取消与最终拒绝规则。
3. 宿主在启动前确定有限截止时间。`execute` 只执行一次。执行中将取消向下传递，超时也触发取消。任何超时都不能证明外部副作用没有发生。
4. 校验规范值，再对值和显示文本分别做输出策略检查。不得只遮盖文本却保留禁止读取的原值。结果超长或不合规时返回 `OUTPUT_INVALID`。
5. 在原作用域内以原子方式提交唯一终态。撤权、停用或取消后未提交的值作废。成功已提交后收到取消，保留原终态。旁观者只能收到经脱敏的只读通知。

## Outcome

[结果结构](schemas/outcome.schema.json) · [成功](examples/ok.json) · [拒绝](examples/denied.json) · [已打开页面](examples/opened.json)

```json
{
  "apiVersion": "0.1",
  "callId": "call_a",
  "isError": false,
  "value": 3,
  "content": [{"type": "text", "text": "3"}]
}
```

`apiVersion` 和 `callId` 必须匹配调用。成功有 `value` 且无 `error`，失败有 `error` 且无 `value`。动作成功值固定为 null，动作无论成败均返回空 `content`。工具结果含一个文本块，1–4096 个码点。字符串规范值最多 4096 个码点。失败说明限 1–256 个码点，不含内部堆栈、密钥和原始参数。

[拒绝调用样例](examples/call-b.json)可与拒绝结果配对。结构有效但工具参数不合规时只能匹配 INVALID_ARGS，目标不存在时只能匹配 UNAVAILABLE。缺字段等结构损坏的调用在进入分派前拒收。

## 错误码

| code | 场景 | 调用方处理 |
| --- | --- | --- |
| INVALID_ARGS | 参数不符、重复 ID 内容冲突 | 修正输入，发起新调用 |
| UNAVAILABLE | 未安装、停用、依赖未就绪、目标失效 | 刷新可用能力，禁止忙等 |
| DENIED | 无授权、策略拒绝或无法询问 | 结束本次调用，不自动重试 |
| CANCELLED | 用户取消或所属任务被释放 | 停止更新，不继续生成 |
| TIMEOUT | 超过宿主截止时间 | 先确认是否存在副作用 |
| OUTPUT_INVALID | 类型、内容或长度越界 | 丢弃原结果，修复处理器 |
| INTERNAL | 未分类执行异常 | 只提供安全说明和本地跟踪号 |

以上错误适用于已识别的调用。无法解析、缺调用 ID 或不支持的版本在接入层拒收，不发送伪造的终态。错误码不等同于供应商 HTTP 状态码。
