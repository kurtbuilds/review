# frozen_string_literal: true

AGENTS = %w[claude codex agy].freeze

# Maps the name an agent signs commits with to the CLI that `agent` names.
# agy signs as Gemini.
SIGNATURES = { 'claude' => 'claude', 'codex' => 'codex', 'gemini' => 'agy', 'agy' => 'agy' }.freeze

# Returns the agents that wrote part of the pull request. Clues: the branch
# prefix, each commit's author name, Co-Authored-By trailers, and Claude
# Code's PR footer. Empty means no clue names an agent.
def pr_agents(pr, commits)
  marks = [pr.dig('head', 'ref')[%r{\A(\w+)/}, 1]]
  commits.each do |commit|
    marks << commit.dig('commit', 'author', 'name').to_s[/\A\w+/]
    marks.concat(commit.dig('commit', 'message').scan(/^Co-Authored-By: (\w+)/i).flatten)
  end
  marks << 'claude' if pr['body'].to_s.include?('Generated with [Claude Code]')
  marks.compact.map { |mark| SIGNATURES[mark.downcase] }.compact.uniq
end
