require 'fileutils'
require 'minitest/autorun'
require_relative 'rule'
require_relative 'edits'

class RuleTest < Minitest::Test
  def rule(settings = '')
    Rule.new("---\npaths: ['**/README.md']\n#{settings}\n---\nReview\n---\nMore instructions")
  end

  def test_matches_readme_additions_at_any_depth
    %w[README.md lib/nested/README.md .github/README.md].each do |filename|
      assert rule.matches?('filename' => filename, 'additions' => 1)
    end
    refute rule.matches?('filename' => 'README.md', 'additions' => 0)
    refute rule.matches?('filename' => 'docs/OTHERREADME.md', 'additions' => 1)
  end

  def test_request
    request = rule.request('abc123', ['a/README.md'])
    assert_includes request, "Review\n---\nMore instructions"
    assert_includes request, 'git diff abc123 HEAD'
    assert_includes request, '- a/README.md'
    refute_match(/\{\w+\}/, request)
    assert_includes rule('action: comment').request('abc123', ['README.md']), 'PASS'
    assert_raises(RuntimeError) { rule('scope: both') }
  end
end

class EditsTest < Minitest::Test
  SOURCE = "first\nsecond\nthird\nfourth\n".freeze

  def edit(path, source = SOURCE)
    Dir.mktmpdir do |dir|
      file = File.join(dir, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, source)
      edits = Edits.new(dir, [path])
      yield file, dir
      edits.collect
    end
  end

  def corrected
    edit('README.md') { |file| File.write(file, SOURCE.sub('second', 'corrected')) }
  end

  def test_ignores_other_files
    edits = edit('README.md') { |_, dir| File.write(File.join(dir, 'other'), 'new') }
    assert_empty edits
  end

  def test_rejects_unsafe_targets
    assert_raises(RuntimeError) { edit('.github/workflows/ci.yml') { |file| File.write(file, 'new') } }
    assert_raises(RuntimeError) { edit('README.md') { |file| File.delete(file) } }
    assert_raises(RuntimeError) do
      edit('README.md') do |file, dir|
        File.write(File.join(dir, 'secret'), 'secret')
        File.delete(file)
        File.symlink('secret', file)
      end
    end
    refute_empty(edit('.github/README.md') { |file| File.write(file, 'new') })
  end

  def test_concurrent_changes
    current = SOURCE.sub('fourth', 'new fourth')
    assert_equal current.sub('second', 'corrected'), corrected.against { current }.fetch('README.md')
    assert_empty corrected.against { SOURCE.sub('second', 'corrected') }
    assert_raises(RuntimeError) { corrected.against { SOURCE.sub('second', 'incompatible') } }
  end
end
