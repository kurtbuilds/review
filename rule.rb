# frozen_string_literal: true

require 'yaml'

class Rule
  attr_reader :agent, :action, :model

  def initialize(markdown)
    prefix, header, @prompt = markdown.split(/^---[ \t]*\r?$/, 3)
    raise 'Expected YAML frontmatter and a prompt' unless prefix == '' && !@prompt.to_s.strip.empty?

    config = YAML.safe_load(header)
    raise 'Expected a YAML mapping' unless config.is_a?(Hash)

    unknown = config.keys - %w[paths agent model action]
    raise "Unknown settings: #{unknown.join(', ')}" unless unknown.empty?

    @paths = config.fetch('paths')
    unless @paths.is_a?(Array) && !@paths.empty? && @paths.all? { |p| p.is_a?(String) && !p.empty? }
      raise 'Expected a nonempty list of paths'
    end

    @agent = config.fetch('agent', 'codex')
    @model = config.fetch('model', nil)
    @action = config.fetch('action', 'commit')
    raise 'Expected codex or claude' unless %w[codex claude].include?(@agent)
    raise 'Expected commit or comment' unless %w[commit comment].include?(@action)
    if config.key?('model') && !(@model.is_a?(String) && @model.match?(/\A[a-zA-Z0-9][a-zA-Z0-9._:-]*\z/))
      raise 'Expected a model ID'
    end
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
