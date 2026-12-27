# frozen_string_literal: true

require 'open3'
require 'tmpdir'

# Runs the rule's CLI in a checkout with its normal tools. The environment has
# no GitHub token.
def run_agent(rule, request, dir)
  env = ENV.to_h.slice('HOME', 'PATH', 'LANG', 'TMPDIR', 'USER', 'LOGNAME')
  commit = rule.action == 'commit'
  Dir.mktmpdir do |out|
    result = File.join(out, 'result.md')
    case rule.agent
    when 'codex'
      args = %w[codex exec --ignore-user-config --ephemeral
                --disable multi_agent --disable plugins -c web_search="disabled"
                -c approval_policy="never" --json]
      args.push('-c', "model_reasoning_effort=\"#{rule.effort}\"", '--sandbox', commit ? 'workspace-write' : 'read-only', '--output-last-message', result)
    when 'claude'
      args = %w[claude -p --strict-mcp-config --no-session-persistence --setting-sources] << ''
      args.push('--allowedTools', "Read,Glob,Grep,Bash(git diff:*),Bash(git show:*),Bash(git log:*),Bash(git blame:*)#{',Edit' if commit}")
      args.push('--effort', rule.effort) if rule.effort
    when 'agy'
      # agy edits files even with --sandbox, so Rule allows it only for
      # comments; edits stay in the throwaway checkout. -p takes the prompt as
      # its value, so it goes last.
      args = %w[agy --sandbox]
      args.push('--effort', rule.effort) if rule.effort
    end
    args.push('--model', rule.model) if rule.model
    args << '-' if rule.agent == 'codex'
    args.push('-p', request) if rule.agent == 'agy'
    output, status = Open3.capture2(env, *args, stdin_data: rule.agent == 'agy' ? '' : request, chdir: dir, unsetenv_others: true)
    abort "#{rule.agent} review failed" unless status.success?
    output = File.read(result) if rule.agent == 'codex'
    abort "#{rule.agent} returned no result" if output.strip.empty?
    output.strip
  end
end
