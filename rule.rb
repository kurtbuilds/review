# frozen_string_literal: true

require 'yaml'
require_relative 'author'

class Rule
  attr_reader :agent, :action, :model, :effort

  def initialize(markdown)
    prefix, header, @prompt = markdown.split(/^---[ \t]*\r?$/, 3)
    raise 'Expected YAML frontmatter and a prompt' unless prefix == '' && !@prompt.to_s.strip.empty?

    config = YAML.safe_load(header)
    raise 'Expected a YAML mapping' unless config.is_a?(Hash)

    unknown = config.keys - %w[paths agent model effort action cross_review]
    raise "Unknown settings: #{unknown.join(', ')}" unless unknown.empty?

    @paths = config.fetch('paths')
    unless @paths.is_a?(Array) && !@paths.empty? && @paths.all? { |p| p.is_a?(String) && !p.empty? }
      raise 'Expected a nonempty list of paths'
    end

    @agent = config.fetch('agent', 'codex')
    @model = config.fetch('model', nil)
    @effort = config.fetch('effort', @agent == 'codex' ? 'low' : nil)
    @action = config.fetch('action', 'commit')
    @cross_review = config.fetch('cross_review', false)
    raise 'Expected codex, claude or agy' unless AGENTS.include?(@agent)
    raise 'Expected commit or comment' unless %w[commit comment].include?(@action)
    raise 'agy has no read-only mode, so it accepts only action: comment' if @agent == 'agy' && @action == 'commit'
    raise 'Expected low, medium, high, xhigh or max' unless [nil, *%w[low medium high xhigh max]].include?(@effort)
    raise 'Expected cross_review: true or false' unless [true, false].include?(@cross_review)
    if config.key?('model') && !(@model.is_a?(String) && @model.match?(/\A[a-zA-Z0-9][a-zA-Z0-9._:-]*\z/))
      raise 'Expected a model ID'
    end
  end

  # A cross-review rule skips pull requests that its own agent helped write.
  def reviews?(authors)
    !(@cross_review && authors.include?(@agent))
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
