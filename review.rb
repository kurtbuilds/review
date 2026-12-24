# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'
require_relative 'agent'
require_relative 'rule'
require_relative 'publisher'

# The runner's locale can be unset, which makes Ruby read text as US-ASCII.
Encoding.default_external = Encoding::UTF_8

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

# Passes the token through the environment, so that it is not stored in the
# checkout that the agent can read.
def checkout(dir, *revisions)
  auth = Base64.strict_encode64("x-access-token:#{TOKEN}")
  env = { 'GIT_CONFIG_COUNT' => '1', 'GIT_CONFIG_KEY_0' => 'http.extraHeader',
          'GIT_CONFIG_VALUE_0' => "Authorization: Basic #{auth}" }
  url = "#{ENV.fetch('GITHUB_SERVER_URL')}/#{ENV.fetch('GITHUB_REPOSITORY')}.git"
  [%w[init -q], ['fetch', '-q', '--depth', '1', url, *revisions],
   ['checkout', '-q', '--detach', revisions.last]].each do |args|
    abort 'Checkout failed' unless system(env, 'git', *args, chdir: dir)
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

paths = matching.map { |file| file.fetch('filename') }
base = github("#{REPO}/compare/#{pr.dig('base', 'sha')}...#{head}?per_page=1", '--jq', '.merge_base_commit.sha').strip
Dir.mktmpdir do |dir|
  checkout(dir, base, head)
  edits = Edits.new(dir, paths)
  result = run_agent(rule, rule.request(base, paths), dir)
  puts result
  if rule.action == 'commit'
    edits.collect
    Publisher.new(pr, ENV.fetch('GITHUB_REPOSITORY'), PR).publish(name, edits) unless edits.empty?
  elsif result != 'PASS'
    body = JSON.generate(event: 'COMMENT', commit_id: head, body: "### #{name} (#{rule.agent})\n\n#{result}")
    github("#{PR}/reviews", '--silent', '--input', '-', body: body)
  end
end
