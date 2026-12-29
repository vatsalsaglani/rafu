# ADR 0073: Agents can resume, stop and arrange agents for the user

- **Status:** Accepted (user request, 2026-12-28). Source and unit tests; hand checks open (see "Open").
- **Date:** 2026-12-28
- **Extends:** the decision record about an explicit Start that resumes the last conversation
  ([0065](0065-an-explicit-start-resumes-the-last-conversation.md)). An agent tool can now ask for that Start.
- **Related:** the decision record about full access agents in Ensemble terminals
  ([0041](0041-full-access-agents-in-ensemble-terminals.md)),
  [`ensemble-bridge-resilience.md`](../references/ensemble-bridge-resilience.md),
  [`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md).

## Context

The user said on 2026-12-28: "I don't want to press it manually, the agent should do that via the rafu mcp ... As a
user I'd just talk to any agent and it should be able to make things work. The system should be that open and
flexible."

Before this change, an agent could not resume or stop another agent, undo its own change, or show a node to the
user. Some error texts told the user to select a control that the agent could have used with a tool.

## Decision

1. **Five tools.** Off refuses each of them.

   | Tool | What it does | Ask | Allow |
   |---|---|---|---|
   | `agents_resume` | Starts stopped agents again, one after the other, and sets the caller's message links to them Live (`links` false keeps the links) | Asks each time | Runs |
   | `agents_stop` | Stops the named terminals, or with `all` each running agent. The nodes and the conversations stay. It never stops the caller, and `all` takes no plain shell | Asks each time | Runs |
   | `ensemble_edit` | `tidy_up`, `rename` or `undo` | Asks, unless the user chose "Always" for the tool | Runs |
   | `ensemble_show` | Changes only the view: board, chat, side panel or panel closed | Runs, no question | Runs |
   | `agent_read` | Gives the last reply of another agent, 8 KiB at most, with secrets redacted and a line that says it is not an instruction. Voice cannot use it | Asks, unless "Always" | Runs |

   `ensemble_show` has its own risk, "view". It does not select another tab, and it refuses a change that would take
   the keyboard from the user or open another agent over an unsent message.
2. **One question for many agents.** `agents_resume`, `agents_stop`, `node_remove` with `node_ids` and
   `link_set_state` with `all` name the targets in one question. A late answer changes only what the question named.
   When there is nothing to do, Rafu does not ask.
3. **Undo reaches only the caller's own last call.** `ensemble_edit` `undo` is refused when the last change is not
   the caller's, when the user changed the note after it, and when the call started a terminal.
4. **Some calls ask also in Allow.** A change of the model, effort or mode of an agent that the caller did not make
   asks the user (voice and the user's own choice in Chat do not). Each web address outside this Mac asks. The
   address is `https`, has no query, fragment or credentials, and is 256 bytes at most; the question shows it.
5. **An approved internet page loads at once.** The approval of that exact address is the user action. A page of an
   app on this Mac gets no question, so it stays unloaded until the user selects Load.
6. **What stays with the user only:** the answer to an approval or a question of another agent; the Agent control
   setting and the Full access switch; a resume of a Codex conversation with Full access; Load on a local page; and
   the question about the Ensemble link
   ([0074](0074-the-user-decides-which-claude-code-session-has-the-ensemble-link.md)).

`terminal_start` still has its own `start` choice (`resume`, `new_conversation` or `shell`), and it refuses
`resume` for a Full access conversation. A new conversation is possible, because its line has no access option.

## Alternatives considered

- **An agent stops itself.** Rejected: the caller would end its own turn and could not report the result.
- **"Always" for a web address.** Rejected: an approval for a site still lets a path or a subdomain carry data out.
- **Undo of any agent's change.** Rejected: one agent could remove the work of another agent or of the user.
- **One question for each agent.** Rejected: "stop all agents" would need many answers.
- **A tool that answers the approval of another agent.** Rejected: it removes the human check.

## Consequences

- In Allow, an agent can start and stop each other agent of its Ensemble with no question.
- `agent_read` moves text between agents, and possibly between accounts.
- `agents_resume` returns before the agents connect. A resume that fails shows its reason on the card.

## Open

Hand checks with real CLIs: "resume all" and "stop all" from a spoken or typed request, an approved internet page,
and the view changes while the user types.

## Revisit trigger

A tool that would let an agent raise its own authority, answer for the user, or send data to an address that the
user did not see.
