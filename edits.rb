# frozen_string_literal: true

require 'open3'
require 'tmpdir'

# The agent's changes to a checkout, limited to the matching files.
class Edits
  def initialize(dir, paths)
    @dir = dir
    @originals = paths.map { |path| [path, read(path)] }.to_h
  end

  # Compares file contents instead of running Git, because the agent can write
  # to the checkout.
  def collect
    @changes = {}
    @originals.each do |path, source|
      proposed = read(path)
      next if proposed == source

      parts = path.downcase.split('/')
      if parts.include?('.git') || (parts.include?('.github') && parts.last != 'readme.md')
        raise 'Cannot edit repository configuration'
      end
      @changes[path] = [source, proposed]
    end
    self
  end

  def empty?
    @changes.empty?
  end

  def paths
    @changes.keys
  end

  def against
    @changes.each_with_object({}) do |(path, (base, proposed)), result|
      current = yield path
      merged = current == base ? proposed : merge(current, base, proposed)
      result[path] = merged unless merged == current
    end
  end

  private

  def read(path)
    file = File.join(@dir, path)
    unless File.file?(file) && File.realpath(file) == File.join(File.realpath(@dir), path)
      raise "Expected a regular file: #{path.dump}"
    end

    File.read(file)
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
