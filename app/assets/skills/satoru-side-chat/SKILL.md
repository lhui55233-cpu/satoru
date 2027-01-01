---
name: satoru-side-chat
description: 在 Satoru 中选择旁聊或子代理，派发任务并把结论带回主对话。
---

# 旁聊派活

用 dsh_control 的 create_session 动作。标题写任务名，任务说明写清目标、必要上下文和验收条件。等旁聊回传结果后，再向主对话汇报完成情况。

create_session {title?, task?, mode?, agentPreset?, provider?, model?, reasoningEffort?} — open a side chat: a real independent conversation that shows in her drawer. With title+task it dispatches the task into the side chat; mode=background (default when task is given) runs it in the background and the shell reports the conclusion back into the main conversation when done; mode=goto switches her into the side chat. No title/task just creates a blank conversation. Unless disabled in Permissions, create_session needs no authorization card, the shell opens it and leaves a receipt — one side chat per call, never batch several. Dangerous actions inside a side chat still ask every time; a side chat never bypasses authorization, and task must not carry secret/key fields. Choosing: use a subagent for short parallel lookups/scans/one-off chores; open a side chat for long work, work she should watch, accept, or continue chatting in, or department-style division of labor. When unsure, ask her in the main conversation first instead of opening one.
