# Tools and approval

Tool schemas validate provider input before application code runs:

```ruby
lookup_report = AimHelm::Tool.define(
  "lookup_report",
  description: "Loads a report by ID.",
  identifier: "reports/lookup",
  schema: AimHelm::Schema.define {
    required(:report_id).filled(:string)
  },
) do |arguments, context|
  report = Reports.fetch(arguments.fetch("report_id"))
  context.broadcast(:"report.loaded", report_id: report.id)
  { report_id: report.id, status: report.status }
end
```

Schemas coerce values and remove undeclared keys. Handlers receive string-keyed arguments and a
context containing application state, session and run IDs, a stable idempotency key, and `broadcast`.
`context.app` holds the application context passed to `agent.run(context:)`.

Return ordinary JSON-compatible content on success. `AimHelm::Tool::Result` can attach host-only
metadata or report an expected failure that the model may act on.

## Ending the run from a tool

Some tools hand the conversation to the person: they show a form or a choice that the application
draws, and the next step depends on the answer. Mark the result of such a tool as final and the run
ends there, without another provider call:

```ruby
ask_choice = AimHelm::Tool.define(
  "ask_choice",
  description: "Shows the person a choice to answer in the application.",
  schema: AimHelm::Schema.define {
    required(:question).filled(:string)
  },
) do |arguments, context|
  context.broadcast(:"choice.shown", question: arguments.fetch("question"))
  AimHelm::Tool::Result.success(content: "The choice is shown.", final: true)
end
```

The run completes on the assistant message that made the call, so `run.text` is whatever the model
wrote before calling the tool, and `run.output` is `nil`. The result is recorded like any other;
the model reads it at the start of the next run, ahead of the next message.

- Only a successful result can be final. A failure is the model's to act on, so the run goes on.
- When one message calls several tools, all of them run. The run ends if any result is final.
- A message queued while the tools ran is still answered before the run ends.
- A run that parks on an approval or a subagent ends once that batch is settled.
- A stop request wins: the run ends as stopped.

Write the content of a final result so that it states what the person was shown. A subagent that
ends on a final result reports that content to its parent, after any text it wrote before the call.
The parent's run goes on: the parent is told what was shown, and it is not stopped.

## Human approval

Use `needs_approval:` when a tool may require a decision:

```ruby
publish = AimHelm::Tool.define(
  "publish",
  description: "Publishes a message externally.",
  needs_approval: true,
  schema: AimHelm::Schema.define {
    required(:message).filled(:string)
  },
) do |arguments, _context|
  Publisher.publish(arguments.fetch("message"))
end
```

The run parks before the handler executes. A later request or process can approve or deny the call:

```ruby
approval = session.pending_approvals.first
session.approve(approval.call_id, by: "user:42", note: "Reviewed")

# Or reject it:
session.deny(approval.call_id, by: "user:42", reason: "Not ready")
```

When a dispatcher is configured, either decision wakes the session automatically. Without one,
resume the parked run explicitly:

```ruby
run = agent.run(session:)
```

Approval requests and decisions are append-only. Before running an approved handler, AimHelm
resolves the tool again, revalidates its arguments, and re-evaluates its approval gate.
