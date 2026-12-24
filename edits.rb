# frozen_string_literal: true

require 'open3'
require 'tmpdir'

class Edits
  def initialize(files, edits)
    raise 'Expected an array of corrections' unless edits.is_a?(Array) && !edits.empty?

    @files = files.each_with_object({}) { |file, index| index[file.fetch('filename')] = file }
    @edits = edits.group_by { |edit| edit.fetch('path') }
    @edits.each_key do |path|
      @files.fetch(path)
      parts = path.downcase.split('/')
      if parts.include?('.git') || (parts.include?('.github') && parts.last != 'readme.md')
        raise 'Cannot edit repository configuration'
      end
    end
  end

  def prepare
    @changes = {}
    @edits.each do |path, edits|
      file = @files.fetch(path)
      source = yield path, file.fetch('sha')
      lines = source.lines
      added = added_lines(file.fetch('patch'))
      replacements = edits.map do |edit|
        before = edit.fetch('before')
        after = edit.fetch('after')
        unless [before, after].all? { |s| s.is_a?(String) && !s.include?("\0") } && !before.empty?
          raise 'Expected exact text replacements'
        end

        range, after = locate(lines.map(&:chomp), before, after)
        unless range.all? { |i| added.delete(i) == lines[i].chomp }
          raise 'Edit overlaps another edit or touches unchanged text'
        end

        newline = lines[range.begin].end_with?("\r\n") ? "\r\n" : "\n"
        replacement = after.lines.map(&:chomp).join(newline)
        replacement += newline if !after.empty? && lines[range.end - 1].end_with?("\n")
        [range, replacement]
      end
      replacements.sort_by { |range, _| range.begin }.reverse_each { |range, text| lines[range] = [text] }
      @changes[path] = [source, lines.join] unless source == lines.join
    end
  end

  def against
    @changes.each_with_object({}) do |(path, (base, proposed)), result|
      current = yield path
      merged = current == base ? proposed : merge(current, base, proposed)
      result[path] = merged unless merged == current
    end
  end

  private

  # Agents sometimes quote part of a line, such as a list item without its
  # marker, or change its whitespace. Widen such an edit to whole lines.
  def locate(lines, before, after)
    target = before.lines.map(&:chomp)
    indices = lines.each_index.select { |i| lines[i, target.size] == target }
    return [indices.first...(indices.first + target.size), after] if indices.size == 1

    text = lines.join("\n")
    words = before.split
    quote = Regexp.new(words.map { |word| Regexp.escape(word) }.join('\s+'))
    match = quote.match(text) unless words.empty?
    unless match && !quote.match?(text, match.begin(0) + 1)
      raise "Edit must identify a unique block of text: #{before.dump}"
    end

    first = match.pre_match.count("\n")
    range = first...(first + match[0].count("\n") + 1)
    replacement = match.pre_match[/[^\n]*\z/] + after.strip + match.post_match[/\A[^\n]*/]
    if after.strip.empty?
      # Do not leave a bare list marker behind.
      replacement = replacement.match?(/[[:alpha:]]/) ? replacement.rstrip : ''
    end
    [range, replacement]
  end

  def added_lines(patch)
    index = nil
    added = {}
    patch.each_line do |line|
      if (header = line.match(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@/))
        index = header[1].to_i - 1
      elsif line.start_with?('+', ' ')
        added[index] = line[1..-1].chomp if line.start_with?('+')
        index += 1
      end
    end
    added
  end

  def merge(current, base, proposed)
    Dir.mktmpdir do |dir|
      { 'current' => current, 'base' => base, 'proposed' => proposed }.each do |name, data|
        File.write(File.join(dir, name), data)
      end
      output, status = Open3.capture2('git', 'merge-file', '-p', 'current', 'base', 'proposed', chdir: dir)
      raise 'Conflicting review edits. Inspect the latest changes and rerun this check.' unless status.success?

      output
    end
  end
end
