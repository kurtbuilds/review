# frozen_string_literal: true

require 'yaml'

class Rule
  attr_reader :agent

  def initialize(markdown)
    prefix, header, @prompt = markdown.split(/^---[ \t]*\r?$/, 3)
    raise 'Expected YAML frontmatter and a prompt' unless prefix == '' && !@prompt.to_s.strip.empty?

    config = YAML.safe_load(header)
    raise 'Expected a YAML mapping' unless config.is_a?(Hash)

    unknown = config.keys - %w[paths agent scope]
    raise "Unknown settings: #{unknown.join(', ')}" unless unknown.empty?

    @paths = config.fetch('paths')
    unless @paths.is_a?(Array) && !@paths.empty? && @paths.all? { |p| p.is_a?(String) && !p.empty? }
      raise 'Expected a nonempty list of paths'
    end

    @agent = config.fetch('agent', 'codex')
    @scope = config.fetch('scope', 'diff')
    raise 'Expected codex or claude' unless %w[codex claude].include?(@agent)
    raise 'Expected diff, files or both' unless %w[diff files both].include?(@scope)
  end

  def matches?(file)
    file.fetch('additions').positive? && @paths.any? do |pattern|
      File.fnmatch?(pattern, file.fetch('filename'), File::FNM_PATHNAME | File::FNM_DOTMATCH)
    end
  end

  def request(files)
    sections = [@prompt.strip]
    files.each do |file|
      name = file.fetch('filename').dump
      if @scope != 'files'
        patch = file['patch']
        raise "Missing patch for #{name}" if patch.to_s.empty?

        sections << "Diff for #{name}\n#{patch}"
      end
      sections << "File #{name}\n#{yield file.fetch('sha')}" if @scope != 'diff'
    end
    sections.join("\n\n")
  end
end
