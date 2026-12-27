# frozen_string_literal: true

AGENTS = %w[claude codex agy].freeze

# Returns the agents that left a mark on the pull request: a branch prefix such
# as `codex/`, a commit name such as `Kurt Wolf (via Codex)`, or Claude Code's
# commit trailer or PR footer. Empty means no clue names an agent.
def pr_agents(pr, commits)
  marks = [pr.dig('head', 'ref')[%r{\A(\w+)/}, 1]]
  commits.each do |commit|
    names = %w[author committer].map { |role| commit.dig('commit', role, 'name') }
    marks.concat(names.map { |name| name.to_s[/\(via (\w+)/i, 1] })
    marks << 'claude' if commit.dig('commit', 'message').match?(/^Co-Authored-By: Claude/i)
  end
  marks << 'claude' if pr['body'].to_s.include?('Generated with [Claude Code]')
  marks.compact.map(&:downcase).uniq & AGENTS
end
