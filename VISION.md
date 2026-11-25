# Cognithorin Vision

## Product identity

**Cognithorin is the human-facing window into a Cognithor agent's world.**

It is not merely an admin dashboard, and it is not a generic chat client. After authenticating to the backend, the user selects an agent and **enters that agent's world** as a recognized participant who can observe, communicate, delegate, and approve.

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
- mailbox: user messages, agent messages, questions, and delegations;
- task/delegation progress and acceptance criteria;
- simulated time, alarms, reminders, and scheduled work;
- installed/enabled apps and their permissions;
- per-app configuration and settings;
- tool calls, parameters, results, errors, and retries;
- approval requests and the user's decisions;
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

## The user is a member of the world

The authenticated user has a stable member identity derived from the backend account, not a fake agent ID.

From inside an agent's world, the user can:

- send an in-world message;
- delegate a structured task with goal, constraints, priority, and acceptance criteria;
- answer an agent's question;
- approve or reject a proposed action;
- pause, resume, or cancel a run where policy permits;
- review progress and the final result.

The agent can also initiate communication: ask for clarification, request approval, report progress, or deliver a completed result.

Every message, delegation, decision, and state change is owner-scoped and recorded in the observable world.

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
4. **Participation, not remote control.** The user acts as a member of the agent world with clear permissions and approvals.
5. **Safe by default.** HTTPS/WSS outside local development, owner isolation, least privilege, redaction, and explicit confirmation for dangerous actions.
6. **Simulator parity.** What the user observes in Cognithorin must match what the simulator and production runner can reproduce.
7. **No drift.** Frontend/backend contracts, event schemas, and app settings are covered by live integration tests in CI.

## Non-goals

- Cognithorin is not an unrestricted remote shell.
- It is not surveillance of hidden model reasoning.
- It is not an admin-only configuration tool.
- It is not a separate agent runtime or a replacement for backend state.
- It must not make generic chat the primary metaphor for agent work.

## Acceptance criteria

The frontend vision is satisfied when a user can:

1. select an agent and enter its Agent World;
2. watch current inference and tool activity live;
3. inspect tabs, context, notes, diary, past actions, mailbox, time, alarms, tasks, errors, and approvals;
4. inspect and edit each app's settings and permissions safely;
5. send a message and delegate a task as a world member;
6. see the delegation enter the agent's world and influence its next turn;
7. answer an agent question and approve or reject a proposed action;
8. disconnect, reconnect, and replay missed events without losing the thread;
9. review a complete, ordered history of what the agent did and why;
10. do all of the above without accessing another owner's agent or secrets.

## Relationship to the backend vision

The backend remains the tab-state agent harness and universal LLM gateway. Cognithorin is its observable, participatory surface.

Any new backend capability must answer two questions before it is complete:

- **How will the user observe it?**
- **How can the user safely participate in it?**
