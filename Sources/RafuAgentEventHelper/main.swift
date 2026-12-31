import Foundation
import RafuCore

// The hook helper: `rafu-agent-events <claude|codex|agy|grok> [spoolDirectory]`
// and, for Claude Code's `PermissionRequest` and the `PreToolUse` of
// Antigravity and Grok Build,
// `rafu-agent-events <claude|agy|grok> <spoolDirectory> --answer`, and for the
// `Stop` of Antigravity and Grok Build,
// `rafu-agent-events <agy|grok> <spoolDirectory> --message-note`.
//
// An observer must never delay or change the agent's decision. In the normal
// mode a 1 s alarm ends the process whatever it is doing; every path exits 0;
// nothing is printed to stdout or stderr, except the JSON object that
// Antigravity needs from every hook (printed first, before any read: `{}`,
// or the pass-through `{"decision":"allow"}` for its answer mode), and the note
// of `ReplyViewCheck` at the `Stop` of the other programs. The
// Claude Code answer mode waits for Rafu's answer for up to
// `AgentAnswerChannel.waitSeconds` and prints a decision only when the person
// chose one in Rafu; its alarm is the last resort. Every other answer mode
// keeps the 1 s alarm.
//
// The Antigravity message note mode reads the `Stop` event first and then
// prints one object: `{}`, or the fixed message note. Its alarm handler
// prints `{}` before it exits, so `agy` always gets a JSON object, also when
// the alarm ends the read. The Grok Build message note mode keeps the silent
// alarm: for Grok no output means "no opinion", and Rafu's `Stop` entry has a
// 2 s timeout. An unknown first argument (an old `cursor` entry) and Grok
// running Rafu's Claude Code entry exit with no event and no output. See
// `AgentEventHelper`.
let arguments = CommandLine.arguments
if AgentEventHelper.isMessageNoteMode(arguments) {
    HelperAlarm.installPrintingEmptyObject()
} else {
    HelperAlarm.installSilent()
}
if AgentEventHelper.isAnswerMode(arguments), arguments.count >= 2, arguments[1] == "claude" {
    alarm(UInt32(AgentAnswerChannel.alarmSeconds))
} else {
    alarm(1)
}
AgentEventHelper.run(arguments: arguments)
exit(0)
