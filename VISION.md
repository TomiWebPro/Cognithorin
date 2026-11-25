# Cognithorin Vision

## Product identity

**Cognithorin is the human-facing window into a Cognithor agent's world.**

It is not merely an admin dashboard, and it is not a generic chat client. After authenticating to the backend, the user selects an agent and **enters that agent's workspace** to observe its state and use communication-related tools through equivalent UI controls.

The backend owns the agent runtime. Cognithorin makes that runtime visible and lets the user act inside it without becoming a second source of truth.

## The core promise

> **Observe everything. Participate safely. Never hide agent state.**

If an agent can see it, change it, or be changed by it, the user must be able to understand what happened, why it happened, and what will happen next.

## The Agent World

Each agent has an **Agent World** view containing:

- current status and active run;
- live inference output while the model is running;
- open tabs and the rebuilt context the agent currently sees;
- notes, diary, and past actions;
- mailbox: user messages, agent messages, and results from existing messaging tools;
- tasks and progress already represented by existing apps;
- simulated time, alarms, reminders, and scheduled work;
- installed/enabled apps and their permissions;
- per-app configuration and settings;
- tool calls, parameters, results, errors, and retries;
- confirmation prompts for existing tool safety gates and the user's decisions;
- a replayable event history.

No important state may exist only in a hidden admin screen or an external log.

## Live inference lane

The Agent World must show a live lane during inference and execution:

- provider-exposed thinking/reasoning deltas, when the provider supplies them;
- assistant output tokens as they arrive;
- model/provider identity and run phase;
- tool request, start, result, failure, and retry events;
- tab, memory, alarm, and task mutations as they occur;
- cancellation, completion, and failure.

When a provider does not expose reasoning content, show the phase/status honestly. **Never fabricate hidden chain-of-thought.**

Events need monotonic sequence IDs, replay from the last seen event, reconnect recovery, and backpressure handling.

## UI equivalents for communication tools

Communication-related tools available to the agent must have equivalent UI controls in Cognithorin.

If the agent can send a message through an existing messaging tool, the user must have a normal message control that uses the same backend path. Other communication tools should be exposed the same way, with identical validation, authorization, and safety gates.

Non-communication tools—such as writing files, running commands, editing code, or executing app actions—do not need duplicate UI controls. Cognithorin observes their calls, results, status, errors, and state changes, but the agent remains the operator.

The frontend should derive communication controls from backend tool schemas wherever possible instead of inventing a parallel interaction protocol.

No special member identity, delegation type, or “ask user” tool is required. Communication uses the existing messaging tools. Human confirmations use existing confirmation gates only when the user is already operating an exposed capability.

Every UI action remains owner-scoped, uses backend authorization, and is recorded in the observable world.

## App settings are part of the world

For every app, the user must be able to inspect and control:

- installation and enabled state for the selected agent;
- manifest-declared configuration fields;
- working directories, allowed roots, allowed hosts, and other permissions;
- confirmation requirements and timeout/output limits;
- secret-bearing settings without exposing the secret value;
- the effect of a settings change on the agent's next turn.

Settings forms should be generated from backend app manifests wherever possible. Secret values are masked, writes are explicit, and changes are observable events.

## Product principles

1. **Backend-authoritative.** Cognithorin renders backend state; it does not invent or silently cache a competing world.
2. **Complete observability.** Every meaningful agent state change is visible or explicitly marked unavailable.
3. **Live, not polled.** Inference, tool execution, and world mutations are streamed while they happen.
4. **Communication parity.** Communication-related agent tools have human UI equivalents with the same backend semantics.
5. **Safe by default.** HTTPS/WSS outside local development, owner isolation, least privilege, redaction, and explicit confirmation for dangerous actions.
6. **Simulator parity.** What the user observes in Cognithorin must match what the simulator and production runner can reproduce.
7. **No drift.** Frontend/backend contracts, event schemas, and app settings are covered by live integration tests in CI.

## Non-goals

- Cognithorin is not an unrestricted remote shell.
- It is not surveillance of hidden model reasoning.
- It is not an admin-only configuration tool.
- It is not a separate agent runtime or a replacement for backend state.
- It does not duplicate non-communication tools such as file writes, command execution, or code editing.
- It does not require a special user-member identity, delegation protocol, or “ask user” tool type.
- It must not make generic chat the primary metaphor for agent work.

## Acceptance criteria

The frontend vision is satisfied when a user can:

1. select an agent and enter its Agent World;
2. watch current inference and tool activity live;
3. inspect tabs, context, notes, diary, past actions, mailbox, time, alarms, tasks, errors, and confirmations;
4. inspect and edit each app's settings and permissions safely;
5. operate communication-related agent tools through equivalent UI controls, including sending a message through the normal message path;
6. see each communication action enter the agent's world and influence its next turn;
7. observe non-communication tool activity and results without being given duplicate file-write or command-execution controls;
8. disconnect, reconnect, and replay missed events without losing the thread;
9. review a complete, ordered history of what the agent did and why;
10. do all of the above without accessing another owner's agent or secrets.

## Relationship to the backend vision

The backend remains the tab-state agent harness and universal LLM gateway. Cognithorin is its observable, participatory surface.

Any new backend capability must answer two questions before it is complete:

- **How will the user observe it?**
- **If it is communication-related, what UI equivalent will let the user use it safely?**
