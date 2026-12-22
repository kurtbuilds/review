# frozen_string_literal: true

require 'yaml'
require 'json'

class Rule
  attr_reader :agent, :action, :model

  def initialize(markdown)
    prefix, header, @prompt = markdown.split(/^---[ \t]*\r?$/, 3)
    raise 'Expected YAML frontmatter and a prompt' unless prefix == '' && !@prompt.to_s.strip.empty?

    config = YAML.safe_load(header)
    raise 'Expected a YAML mapping' unless config.is_a?(Hash)

    unknown = config.keys - %w[paths agent model include_context action]
    raise "Unknown settings: #{unknown.join(', ')}" unless unknown.empty?

    @paths = config.fetch('paths')
    unless @paths.is_a?(Array) && !@paths.empty? && @paths.all? { |p| p.is_a?(String) && !p.empty? }
      raise 'Expected a nonempty list of paths'
    end

    @agent = config.fetch('agent', 'codex')
    @model = config.fetch('model', nil)
    @action = config.fetch('action', 'commit')
    @context = config.fetch('include_context', ['matching_diff'])
    raise 'Expected codex or claude' unless %w[codex claude].include?(@agent)
    raise 'Expected commit or comment' unless %w[commit comment].include?(@action)
    if config.key?('model') && !(@model.is_a?(String) && @model.match?(/\A[a-zA-Z0-9][a-zA-Z0-9._:-]*\z/))
      raise 'Expected a model ID'
    end
    valid = %w[matching_diff matching_files pr_diff pr_description]
    unless @context.is_a?(Array) && (@context - valid).empty? && (@context & valid.first(3)).any?
      raise 'Include matching_diff, matching_files or pr_diff and optionally pr_description'
    end
  end

  def matches?(file)
    file.fetch('additions').positive? && @paths.any? do |pattern|
      File.fnmatch?(pattern, file.fetch('filename'), File::FNM_PATHNAME | File::FNM_DOTMATCH)
    end
  end

  def request(pr, files)
    data = { repository: pr.dig('base', 'repo', 'full_name'), number: pr.fetch('number'),
             title: pr.fetch('title'), base: pr.dig('base', 'ref'), head: pr.dig('head', 'ref') }
    data[:description] = pr['body'] if @context.include?('pr_description')
    data[:files] = []
    files.each do |file|
      matched = matches?(file)
      next unless matched || @context.include?('pr_diff')

      item = { path: file.fetch('filename'), matching: matched }
      if @context.include?('pr_diff') || @context.include?('matching_diff')
        raise "Missing patch for #{item[:path].dump}" if file['patch'].to_s.empty?

        item[:diff] = file['patch']
      end
      item[:contents] = yield file.fetch('sha') if matched && @context.include?('matching_files')
      data[:files] << item
    end
    [@prompt, File.read(File.join(__dir__, 'instructions.md')),
     File.read(File.join(__dir__, "#{@action}.md")), JSON.generate(data)].map(&:strip).join("\n\n")
  end
end
