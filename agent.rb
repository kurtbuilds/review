# frozen_string_literal: true

require 'open3'
require 'shellwords'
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
      # agy has no read-only mode. For comment rules, edits stay in the
      # throwaway checkout.
      args = %w[agy --sandbox]
      # agy lists each effort level as its own model, such as
      # gemini-4-neon-medium.
      if rule.model
        model = [rule.model, rule.effort].compact.join('-')
        # agy hangs instead of failing on an unknown model.
        listing, = Open3.capture2(env, 'agy', 'models', unsetenv_others: true)
        models = listing.lines.select { |line| line.include?("\t") }.map { |line| line.split("\t").first }
        abort "agy has no model #{model}. Expected one of:\n#{models.join("\n")}" unless models.include?(model)
        args.push('--model', model)
      elsif rule.effort
        args.push('--effort', rule.effort)
      end
    end
    args.push('--model', rule.model) if rule.model && rule.agent != 'agy'
    args << '-' if rule.agent == 'codex'
    puts "Command: #{args.shelljoin}"
    # agy's -p takes the prompt as its value; the other CLIs read stdin.
    args.push('-p', request) if rule.agent == 'agy'
    output, status = Open3.capture2(env, *args, stdin_data: rule.agent == 'agy' ? '' : request, chdir: dir, unsetenv_others: true)
    abort "#{rule.agent} exited with #{status.exitstatus}. Output:\n#{output}" unless status.success?
    output = File.read(result) if rule.agent == 'codex'
    abort "#{rule.agent} returned no result" if output.strip.empty?
    output.strip
  end
end
