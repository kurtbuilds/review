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
    assert_raises(RuntimeError) { rule('skip: {agent: [gemini]}') }
    assert_raises(RuntimeError) { rule('skip: {user: [dana]}') }
    assert_raises(RuntimeError) { rule('skip: [codex]') }
    assert_raises(RuntimeError) { rule('effort: extreme') }
    assert_equal 'low', rule.effort
    assert_nil rule('agent: claude').effort
  end

  def test_skip_agent
    assert_equal %w[codex], rule('skip: {agent: codex}').skipped_agents(%w[codex])
    codex = rule("skip:\n  agent: [codex]")
    assert_equal %w[codex], codex.skipped_agents(%w[claude codex])
    assert_empty codex.skipped_agents(%w[claude])
    assert_empty codex.skipped_agents([])
    assert_empty rule.skipped_agents(%w[codex])
  end
end

class AuthorTest < Minitest::Test
  def commit(name, message = 'Change')
    { 'commit' => { 'author' => { 'name' => name }, 'committer' => { 'name' => 'GitHub' }, 'message' => message } }
  end

  def test_pr_agents
    pr = { 'head' => { 'ref' => 'shape-before-code' }, 'body' => '' }
    assert_empty pr_agents(pr, [commit('Kurt Wolf')])
    assert_equal %w[codex], pr_agents(pr.merge('head' => { 'ref' => 'codex/fix' }), [commit('admin')])
    assert_equal %w[codex], pr_agents(pr, [commit('Codex')])
    assert_equal %w[agy], pr_agents(pr, [commit('Kurt Wolf', "Fix\n\nCo-Authored-By: Gemini <gemini@agent.invalid>")])
    assert_equal %w[claude], pr_agents(pr, [commit('Kurt Wolf', "Fix\n\nCo-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>")])
    assert_equal %w[claude], pr_agents(pr.merge('body' => "🤖 Generated with [Claude Code](https://claude.com/claude-code)"), [])
    assert_empty pr_agents(pr.merge('head' => { 'ref' => 'kurt/fix' }), [commit('Kurt Wolf', "Fix\n\nCo-Authored-By: Dana <d@x>")])
    mixed = pr_agents(pr.merge('head' => { 'ref' => 'claude/fix' }), [commit('Codex')])
    assert_equal %w[claude codex], mixed.sort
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
