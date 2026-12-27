# frozen_string_literal: true

RSpec.describe AimHelm::Subagents::Report do
  let(:record) do
    AimHelm::Subagents::Record.new(
      session_id: "child-1",
      parent_session_id: "parent-1",
      run_id: "turn-1",
      parent_run_id: "parent-turn-1",
      call_id: "call-1",
      name: "researcher",
      task: "Research",
      mode: :background,
      options: AimHelm::Agent::Record.new(
        system: "Research carefully.",
        model: "gpt-latest-luna",
      ),
    )
  end
  let(:assistant) do
    {
      content: [{ type: "text", text: "Research complete" }],
      model: "gpt-latest-luna",
      provider: :openai,
      stop_reason: :stop,
    }
  end

  it "reconstructs a terminal child report from its turn entries" do
    entries = [
      entry(:assistant, assistant, id: 1),
      entry(:terminal, { outcome: :done }, id: 2),
    ]

    report = described_class.from(entries:, record:)

    expect(report).to have_attributes(
      id: "child-1",
      name: "researcher",
      status: :completed,
      text: "Research complete",
      error: nil,
      terminal_entry_id: "2",
    )
  end

  it "does not build a report before the child reaches a terminal" do
    expect(described_class.from(entries: [entry(:assistant, assistant, id: 1)], record:)).to be_nil
  end

  describe "a child that ended on a final tool result" do
    let(:tool_call) do
      { "type" => "tool_call", "id" => "call-ask", "name" => "ask", "arguments" => {} }
    end
    let(:result) do
      { call_id: "call-ask", output: "The choice is shown.", error: false, final: true }
    end

    it "reports the result when the child wrote nothing" do
      entries = [
        entry(:assistant, assistant.merge(content: [tool_call], stop_reason: :tool_use), id: 1),
        entry(:tool_result, result, id: 2),
        entry(:terminal, { outcome: :done }, id: 3),
      ]

      report = described_class.from(entries:, record:)

      expect(report.text).to eq("The choice is shown.")
      expect(report.message).to end_with("finished completed:\nThe choice is shown.")
    end

    it "reports the result after what the child wrote" do
      content = [{ "type" => "text", "text" => "Two reports match." }, tool_call]
      entries = [
        entry(:assistant, assistant.merge(content:, stop_reason: :tool_use), id: 1),
        entry(:tool_result, result, id: 2),
        entry(:terminal, { outcome: :done }, id: 3),
      ]

      report = described_class.from(entries:, record:)

      expect(report.text).to eq("Two reports match.\n\nThe choice is shown.")
    end

    it "leaves out a result that is not final" do
      entries = [
        entry(:assistant, assistant.merge(content: [tool_call], stop_reason: :tool_use), id: 1),
        entry(:tool_result, result.except(:final), id: 2),
        entry(:terminal, { outcome: :failed, error: "boom" }, id: 3),
      ]

      report = described_class.from(entries:, record:)

      expect(report.text).to be_nil
      expect(report.message).to end_with("finished failed:\nboom")
    end
  end

  def entry(kind, payload, id:)
    AimHelm::Session::Record.new(
      id:,
      session_id: "child-1",
      kind: kind.to_s,
      payload:,
      run_id: "turn-1",
      created_at: Time.at(0).utc,
    )
  end
end
