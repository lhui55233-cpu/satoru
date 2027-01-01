# Satoru 第三方声明

Satoru 的手机端源自 ccch1mneyyy 的 [dsh-go](https://github.com/ccch1mneyyy/dsh-go)，采用 [AGPL-3.0](LICENSE)。应用内的许可登记见 [third_party_licenses.dart](app/lib/ui/common/third_party_licenses.dart)。

## DeepSeek Harness

下列运行时补丁改编自 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)，适配 Satoru 锁定的 `@deepseek-ai/dsh@0.3.0-rc.2`。DeepSeek 保留原版权。应用内的 DeepSeek Harness 条目同样包含下列 MIT 声明。

| 上游源码与提交 | Satoru 补丁 |
| --- | --- |
| [session-persistence-jsonl / storage.ts](https://github.com/deepseek-ai/deepseek-harness/commit/c2b9b4c2e22ad794facdb0b5a56657229f64442b) · [index.ts、win32.ts](https://github.com/deepseek-ai/deepseek-harness/commit/eda92c72f1b4c00180f02b4aabb7882e42e7b263) | [JSONL 存储](runtime/patches/dsh-session-persistence-jsonl.diff) |
| [llm / content.ts](https://github.com/deepseek-ai/deepseek-harness/commit/f998b7b13b6cc7816d27f5b1a6c20012277538cc) | [图片引用](runtime/patches/dsh-llm.diff) |
| [compaction-basic / summarizer.ts](https://github.com/deepseek-ai/deepseek-harness/commit/ebd9fad9f48a703aa051f299ce7419914d714899) | [摘要模型配置](runtime/patches/dsh-compaction-basic.diff) |
| [subagent / manager.ts、tool-subagent / index.ts](https://github.com/deepseek-ai/deepseek-harness/commit/0e637d5766038a39892bbc9b7f0a87fb53b85dbd) | [子会话继承](runtime/patches/dsh-subagent.diff) · [委派工具](runtime/patches/dsh-tool-subagent.diff) |

```text
MIT License

Copyright (c) 2026 DeepSeek

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
