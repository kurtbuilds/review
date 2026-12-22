# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'
require_relative 'rule'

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

def changed_files(pr)
  files = JSON.parse(github("#{PR}/files?per_page=100", '--paginate', '--slurp')).flatten(1)
  abort 'Incomplete PR file list. Check the current PR size and retry.' unless files.size == pr.fetch('changed_files')
  files
end

def review_changes(agent, request)
  env = ENV.to_h.slice('HOME', 'PATH', 'LANG', 'TMPDIR', 'USER', 'LOGNAME')
  Dir.mktmpdir do |dir|
    case agent
    when 'codex'
      args = %w[codex exec --ignore-user-config --ephemeral --skip-git-repo-check
                --sandbox read-only --disable shell_tool --disable unified_exec
                --disable multi_agent --disable plugins -c web_search="disabled"
                --json --output-last-message findings.md -]
    when 'claude'
      args = ['claude', '-p', '--tools', '', '--strict-mcp-config',
              '--setting-sources', '', '--no-session-persistence']
    end
    output, status = Open3.capture2(env, *args, stdin_data: request, chdir: dir, unsetenv_others: true)
    abort "#{agent} review failed" unless status.success?
    output = File.read(File.join(dir, 'findings.md')) if agent == 'codex'
    abort "#{agent} returned no findings or PASS" if output.strip.empty?
    output.strip
  end
end

pr = JSON.parse(github(PR))
files = changed_files(pr)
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
files.select! { |file| rule.matches?(file) }
exit if files.empty?

request = rule.request(files) do |sha|
  github("#{REPO}/git/blobs/#{sha}", '-H', 'Accept: application/vnd.github.raw+json')
end
findings = review_changes(rule.agent, request)
exit if findings == 'PASS'
abort 'PR changed during review. Rerun this job.' unless github(PR, '--jq', '.head.sha').strip == head

body = JSON.generate(event: 'COMMENT', commit_id: head, body: "### #{name} (#{rule.agent})\n\n#{findings}")
github("#{PR}/reviews", '--silent', '--input', '-', body: body)
