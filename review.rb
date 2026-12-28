# frozen_string_literal: true

require 'json'
require 'open3'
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
  commits = JSON.parse(github("#{PR}/commits?per_page=100", '--paginate', '--slurp')).flatten(1)
  agents = pr_agents(pr, commits)
  puts "PR ##{pr.fetch('number')}: #{pr.fetch('title')}"
  puts "Branch: #{pr.dig('head', 'ref')}, #{commits.size} commits, #{files.size} files"
  puts "PR from agents: #{agents.empty? ? 'none found' : agents.join(', ')}"
  matches = names.select do |id|
    rule = read_rule(id)
    skipped = rule.skipped_agents(agents)
    status = if skipped.any? then "skip: PR from #{skipped.join(', ')}"
             elsif files.none? { |file| rule.matches?(file) } then 'skip: no matching files'
             else 'run'
             end
    puts "  #{id}: #{status}"
    status == 'run'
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
dir = ENV.fetch('GITHUB_WORKSPACE')
checked_out, = Open3.capture2('git', 'rev-parse', 'HEAD', chdir: dir)
abort 'PR changed after checkout. Rerun this check.' unless checked_out.strip == head

puts "PR ##{pr.fetch('number')}: #{pr.fetch('title')}"
puts "Rule: #{name} (#{rule.agent}, model #{rule.model || 'default'}, effort #{rule.effort || 'default'}, #{rule.action})"
puts "Diff: #{base[0, 12]}..#{head[0, 12]}"
puts "Files:", paths.map { |path| "  #{path}" }
request = rule.request(base, paths)
puts '::group::Prompt', request, '::endgroup::'
edits = Edits.new(dir, paths)
started = Time.now
result = run_agent(rule, request, dir)
puts "Agent finished in #{(Time.now - started).round}s"
puts '::group::Result', result, '::endgroup::'
if rule.action == 'commit'
  edits.collect
  puts edits.empty? ? 'No edits' : "Edited: #{edits.paths.join(', ')}"
  Publisher.new(pr, ENV.fetch('GITHUB_REPOSITORY'), PR).publish(name, edits) unless edits.empty?
elsif result != 'PASS'
  body = JSON.generate(event: 'COMMENT', commit_id: head, body: "### #{name} (#{rule.agent})\n\n#{result}")
  github("#{PR}/reviews", '--silent', '--input', '-', body: body)
  puts 'Posted review comment'
else
  puts 'PASS: no comment'
end
