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

  def test_diff_only_does_not_fetch_blobs_or_drop_markdown_separators
    rule = Rule.new("---\npaths: ['*.md']\n---\nReview\n---\nMore instructions")
    request = rule.request([{ 'filename' => 'a.md', 'patch' => '+new' }])
    assert_includes request, "Review\n---\nMore instructions"
    assert_includes request, '+new'
    assert_raises(RuntimeError) { rule.request([{ 'filename' => 'a.md' }]) }
  end

  def test_both_uses_the_exact_changed_blob
    rule = Rule.new("---\npaths: ['*.md']\nscope: both\n---\nReview changes.")
    file = { 'filename' => 'a.md', 'patch' => '+new', 'sha' => 'blob' }
    request = rule.request([file]) do |sha|
      assert_equal 'blob', sha
      "old\nnew"
    end
    assert_includes request, '+new'
    assert_includes request, "old\nnew"
  end
end
