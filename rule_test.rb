require 'minitest/autorun'
require_relative 'rule'

class RuleTest < Minitest::Test
  def test_matches_readme_additions_at_any_depth
    rule = Rule.new("---\npaths: ['**/README.md']\n---\nReview changes.")
    %w[README.md lib/nested/README.md .github/README.md].each do |filename|
      assert rule.matches?('filename' => filename, 'additions' => 1)
    end
    refute rule.matches?('filename' => 'README.md', 'additions' => 0)
    refute rule.matches?('filename' => 'docs/OTHERREADME.md', 'additions' => 1)
  end

  PR = { 'number' => 7, 'title' => 'Update', 'body' => 'sensitive description' }.freeze
  FILE = { 'filename' => 'a.md', 'patch' => "@@ -1 +1,2 @@\n old\n+new", 'additions' => 1, 'sha' => 'blob' }.freeze
  OTHER = FILE.merge('filename' => 'other.rs', 'patch' => '+unrelated').freeze

  def rule(settings = '')
    Rule.new("---\npaths: ['*.md']\n#{settings}\n---\nReview\n---\nMore instructions")
  end

  def test_defaults
    assert_equal 'commit', rule.action
    request = rule.request(PR, [FILE, OTHER])
    assert_includes request, "Review\n---\nMore instructions"
    assert_includes request, '+new'
    refute_includes request, 'unrelated'
    refute_includes request, PR['body']
    assert_raises(RuntimeError) { rule.request(PR, [FILE.merge('patch' => nil)]) }
    assert_raises(RuntimeError) { rule('scope: both') }
  end

  def test_context_and_agent
    selected = rule("agent: claude\nmodel: sonnet\naction: comment\ninclude_context: [pr_diff, matching_files, pr_description]")
    assert_equal 'sonnet', selected.model
    assert_equal 'comment', selected.action
    request = selected.request(PR, [FILE, OTHER]) do |sha|
      assert_equal 'blob', sha
      "old\nnew"
    end
    assert_includes request, '+unrelated'
    assert_includes request, PR['body']
    assert_includes request, 'old\nnew'
  end
end

require_relative 'publisher'

class EditsTest < Minitest::Test
  FILE = { 'filename' => 'README.md', 'sha' => 'blob', 'patch' => "@@ -1,2 +1,3 @@\n first\n+second\n third" }.freeze
  CHANGE = { 'path' => 'README.md', 'before' => 'second', 'after' => 'corrected' }.freeze
  SOURCE = "first\nsecond\nthird\nfourth\n".freeze

  def prepare(edits = [CHANGE], source = SOURCE)
    changes = Edits.new([FILE], edits)
    changes.prepare { source }
    changes
  end

  def test_rejects_unsafe_targets
    assert_raises(KeyError) { prepare([CHANGE.merge('path' => 'other')]) }
    assert_raises(RuntimeError) { prepare([CHANGE.merge('before' => 'first')]) }
    assert_raises(RuntimeError) { prepare([CHANGE, CHANGE]) }
    assert_raises(RuntimeError) { prepare([CHANGE], SOURCE + "second\n") }
  end

  def test_concurrent_changes
    current = SOURCE.sub('fourth', 'new fourth')
    assert_equal current.sub('second', 'corrected'), prepare.against { current }.fetch('README.md')
    assert_empty prepare.against { SOURCE.sub('second', 'corrected') }
    assert_raises(RuntimeError) { prepare.against { SOURCE.sub('second', 'incompatible') } }
  end

  def test_github_readme_and_workflow_paths
    readme = '.github/README.md'
    workflow = '.github/workflows/ci.yml'
    changes = Edits.new([FILE.merge('filename' => readme)], [CHANGE.merge('path' => readme)])
    changes.prepare { SOURCE }
    assert_equal [readme], changes.against { SOURCE }.keys
    assert_raises(RuntimeError) do
      Edits.new([FILE.merge('filename' => workflow)], [CHANGE.merge('path' => workflow)])
    end
  end

  def test_partial_line_quotes_keep_the_rest_of_the_line
    source = "- One rule, and\n  another.\nKeep this. Drop\nthat.\n"
    file = FILE.merge('patch' => "@@ -0,0 +1,4 @@\n" + source.lines.map { |line| "+#{line}" }.join)
    apply = lambda do |before, after|
      edits = Edits.new([file], [CHANGE.merge('before' => before, 'after' => after)])
      edits.prepare { source }
      edits.against { source }.fetch('README.md')
    end
    assert_equal "- One rule.\nKeep this. Drop\nthat.\n", apply.call("One rule, and\n  another.", 'One rule.')
    assert_equal "Keep this. Drop\nthat.\n", apply.call("One rule, and\n  another.", '')
    assert_equal "- One rule, and\n  another.\nKeep this.\n", apply.call("Drop\nthat.", '')
    assert_equal "- One rule.\nKeep this. Drop\nthat.\n", apply.call("- One rule, and\n   another.", '- One rule.')
    assert_raises(RuntimeError) { apply.call('th', '') }
    assert_raises(RuntimeError) { prepare([CHANGE.merge('before' => 'irst')]) }
  end

  def test_deletion
    assert_equal "first\nthird\nfourth\n", prepare([CHANGE.merge('after' => '')]).against { SOURCE }.fetch('README.md')
  end
end

class ParallelReviewTest < Minitest::Test
  def test_ten_reviews_of_one_revision_preserve_all_independent_fixes
    source = (1..10).map { |i| "item #{i}\nseparator\n" }.join
    patch = "@@ -0,0 +1,20 @@\n" + source.lines.map { |line| "+#{line}" }.join
    file = { 'filename' => 'notes.md', 'sha' => 'original', 'patch' => patch }
    reviews = (1..10).map do |i|
      edit = { 'path' => 'notes.md', 'before' => "item #{i}", 'after' => "fixed #{i}" }
      edits = Edits.new([file], [edit])
      edits.prepare { source }
      edits
    end
    final = reviews.reverse.reduce(source) do |head, edits|
      edits.against { head }.fetch('notes.md')
    end
    assert_equal source.gsub('item', 'fixed'), final
  end
end
