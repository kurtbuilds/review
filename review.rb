# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'
require_relative 'rule'
require_relative 'publisher'

TOKEN = ENV.delete('GH_TOKEN')
REPO = "repos/#{ENV.fetch('GITHUB_REPOSITORY')}"
PR = "#{REPO}/pulls/#{Integer(ENV.fetch('PR_NUMBER'))}"
RULES = "#{REPO}/contents/.github/reviews"
REF = ENV.fetch('GITHUB_SHA')
RULE_NAME = /\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z/

def github(*args, body: '')
  output, status = Open3.capture2({ 'GH_TOKEN' => TOKEN }, 'gh', 'api', *args, stdin_data: body)
  abort 'GitHub API request failed' unless status.success?
  output
end

def read_rule(name)
  raise 'Invalid rule name' unless RULE_NAME.match?(name)

  Rule.new(github("#{RULES}/#{name}.md?ref=#{REF}", '-H', 'Accept: application/vnd.github.raw+json'))
end

def changed_files
  files = JSON.parse(github("#{PR}/files?per_page=100", '--paginate', '--slurp')).flatten(1)
  files
end

def review_changes(rule, request)
  agent = rule.agent
  env = ENV.to_h.slice('HOME', 'PATH', 'LANG', 'TMPDIR', 'USER', 'LOGNAME')
  Dir.mktmpdir do |dir|
    case agent
    when 'codex'
      args = %w[codex exec --ignore-user-config --ephemeral --skip-git-repo-check
                --sandbox read-only --disable shell_tool --disable unified_exec
                --disable multi_agent --disable plugins -c web_search="disabled"
                -c approval_policy="never" -c model_reasoning_effort="low"
                --json --output-last-message findings.md]
    when 'claude'
      args = ['claude', '-p', '--tools', '', '--strict-mcp-config',
              '--setting-sources', '', '--no-session-persistence']
    end
    args.concat(['--model', rule.model]) if rule.model
    args << '-' if agent == 'codex'
    output, status = Open3.capture2(env, *args, stdin_data: request, chdir: dir, unsetenv_others: true)
    abort "#{agent} review failed" unless status.success?
    output = File.read(File.join(dir, 'findings.md')) if agent == 'codex'
    abort "#{agent} returned no findings or PASS" if output.strip.empty?
    output.strip
  end
end

def snapshot
  pr = JSON.parse(github(PR))
  5.times do
    files = changed_files
    latest = JSON.parse(github(PR))
    if %w[head base].all? { |side| pr.dig(side, 'sha') == latest.dig(side, 'sha') }
      abort 'Incomplete PR file list' unless files.size == pr.fetch('changed_files')

      return pr, files
    end
    pr = latest
  end
  abort 'PR changed while reading files. Rerun this check.'
end

pr, files = snapshot
name = ENV.fetch('RULE')
if name.empty?
  entries = JSON.parse(github("#{RULES}?ref=#{REF}"))
  names = entries.select { |entry| entry['type'] == 'file' && entry['name'].end_with?('.md') }
                 .map { |entry| entry['name'].delete_suffix('.md') }
  matches = names.select do |id|
    rule = read_rule(id)
    files.any? { |file| rule.matches?(file) }
  end
  File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |out| out.puts "rules=#{JSON.generate(matches)}" }
  exit
end

rule = read_rule(name)
head = pr.fetch('head').fetch('sha')
matching = files.select { |file| rule.matches?(file) }
exit if matching.empty?

request = rule.request(pr, files) do |sha|
  github("#{REPO}/git/blobs/#{sha}", '-H', 'Accept: application/vnd.github.raw+json')
end
findings = review_changes(rule, request)
exit if findings == 'PASS'
if rule.action == 'commit'
  corrections = JSON.parse(findings)
  exit if corrections == []
  edits = Edits.new(matching, corrections)
  Publisher.new(pr, ENV.fetch('GITHUB_REPOSITORY'), PR).publish(name, edits)
else
  body = JSON.generate(event: 'COMMENT', commit_id: head, body: "### #{name} (#{rule.agent})\n\n#{findings}")
  github("#{PR}/reviews", '--silent', '--input', '-', body: body)
end
