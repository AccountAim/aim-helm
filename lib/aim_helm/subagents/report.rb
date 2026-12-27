# frozen_string_literal: true

module AimHelm
  module Subagents
    # A finished child turn reduced to what the parent needs: status, the child's last assistant
    # text, and any error, tagged with the terminal entry that produced it. A child that ended
    # on a final tool result wrote no closing answer, so that result's content follows the
    # text. `from` returns nil while the terminal entry is absent, so callers read nil as "not
    # finished".
    class Report < Dry::Struct
      attribute :error, Types::String.optional.default(nil)
      attribute :id, Types::String
      attribute :name, Types::String
      attribute :status, Types::Coercible::Symbol.enum(:completed, :failed, :stopped)
      attribute :terminal_entry_id, Types::Coercible::String
      attribute :text, Types::String.optional.default(nil)

      class << self
        def from(entries:, record:)
          terminal = entries.find do
            it.kind == "terminal" && it.run_id == record.run_id
          end
          return unless terminal

          payload = terminal.payload
          new(
            id: record.session_id,
            name: record.name,
            status: canonical_status(payload.fetch("outcome")),
            text: response_text(entries, record.run_id),
            error: payload["error"],
            terminal_entry_id: terminal.id,
          )
        end

        private

        def response_text(entries, run_id)
          turn_entries = entries.select { it.run_id == run_id }
          messages = Replay.messages(turn_entries)
          index = messages.rindex { it.role == :assistant }
          return unless index

          final = final_call_ids(turn_entries)
          results = messages.drop(index + 1).select { final.include?(it.tool_call_id) }
          text = [messages[index], *results].map(&:text).reject(&:empty?).join("\n\n")
          text unless text.empty?
        end

        def final_call_ids(entries)
          entries.filter_map do
            it.payload["call_id"] if it.kind == "tool_result" && it.payload["final"]
          end
        end

        def canonical_status(outcome)
          outcome.to_sym == :done ? :completed : outcome
        end
      end

      def output = dump.except("terminal_entry_id")
      def message = "Sub-agent #{name} (#{id}) finished #{status}:\n#{text || error || status}"
      def dump = Types::JsonObject[to_h.compact]
    end
  end
end
