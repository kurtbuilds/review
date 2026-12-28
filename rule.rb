# frozen_string_literal: true

require 'yaml'
require_relative 'author'

class Rule
  SETTINGS = %w[paths agent model effort action skip_prs_from_agents].freeze
  EFFORTS = %w[low medium high xhigh max].freeze

  attr_reader :agent, :action, :model, :effort, :skip_prs_from_agents

  def initialize(markdown)
    prefix, header, @prompt = markdown.split(/^---[ \t]*\r?$/, 3)
    raise 'Expected YAML frontmatter and a prompt' unless prefix == '' && !@prompt.to_s.strip.empty?

    config = YAML.safe_load(header)
    raise 'Expected a YAML mapping' unless config.is_a?(Hash)

    unknown = config.keys - SETTINGS
    raise "Unknown settings: #{unknown.join(', ')}. Expected #{SETTINGS.join(', ')}" unless unknown.empty?

    @paths = config.fetch('paths')
    unless @paths.is_a?(Array) && !@paths.empty? && @paths.all? { |p| p.is_a?(String) && !p.empty? }
      raise 'Expected a nonempty list of paths'
    end

    @agent = config.fetch('agent', 'codex')
    @model = config.fetch('model', nil)
    @effort = config.fetch('effort', @agent == 'codex' ? 'low' : nil)
    @action = config.fetch('action', 'commit')
    @skip_prs_from_agents = config.fetch('skip_prs_from_agents', [])
    raise "Unknown agent #{@agent}. Expected #{AGENTS.join(', ')}" unless AGENTS.include?(@agent)
    raise "Unknown action #{@action}. Expected commit, comment" unless %w[commit comment].include?(@action)
    raise "Unknown effort #{@effort}. Expected #{EFFORTS.join(', ')}" unless @effort.nil? || EFFORTS.include?(@effort)
    unless @skip_prs_from_agents.is_a?(Array) && (@skip_prs_from_agents - AGENTS).empty?
      raise "Unknown skip_prs_from_agents #{@skip_prs_from_agents.inspect}. Expected a list of #{AGENTS.join(', ')}"
    end
    if config.key?('model') && !(@model.is_a?(String) && @model.match?(/\A[a-zA-Z0-9][a-zA-Z0-9._:-]*\z/))
      raise "Invalid model #{@model.inspect}. Expected a model ID such as gpt-6.3-astra, claude-opus-5-5, or gemini-4-neon"
    end
  end

  # The PR's agents that this rule skips.
  def skipped_agents(pr_agents)
    @skip_prs_from_agents & pr_agents
  end

  def matches?(file)
    file.fetch('additions').positive? && @paths.any? do |pattern|
      File.fnmatch?(pattern, file.fetch('filename'), File::FNM_PATHNAME | File::FNM_DOTMATCH)
    end
  end

  def request(base, paths)
    task = [File.read(File.join(__dir__, 'instructions.md')), File.read(File.join(__dir__, "#{@action}.md"))]
    task[0] = task[0].sub('{base}', base).sub('{files}') { paths.map { |path| "- #{path}" }.join("\n") }
    [@prompt, *task].map(&:strip).join("\n\n")
  end
end
