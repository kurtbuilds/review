# frozen_string_literal: true

require 'base64'
require_relative 'edits'

class Publisher
  MUTATION = <<~GRAPHQL
    mutation($input: CreateCommitOnBranchInput!) {
      createCommitOnBranch(input: $input) { commit { oid } }
    }
  GRAPHQL

  def initialize(pr, repo, number)
    @repo = repo
    @number = number
    @original = pr.dig('head', 'sha')
    @branch = pr.dig('head', 'ref')
    @base = pr.dig('base', 'ref')
    @trees = {}
    @blobs = {}
  end

  def publish(name, edits)
    edits.prepare do |path, sha|
      raise 'Diff does not match reviewed revision' unless blob_id(@original, path) == sha

      blob(sha)
    end
    previous = nil
    stale_reads = 0
    16.times do
      pr = JSON.parse(github(@number))
      head = checked_head(pr)
      # The PR endpoint can lag behind the branch after a competing commit.
      if head == previous
        stale_reads += 1
        raise 'GitHub rejected review commit. Check branch rules and permissions.' if stale_reads > 4

        sleep(2**(stale_reads - 1) + rand)
        next
      end
      stale_reads = 0

      changes = edits.against { |path| blob(blob_id(head, path)) }
      return if changes.empty? || commit(name, head, changes)

      previous = head
      sleep(rand * 1.5)
    end
    raise 'Branch kept changing. Rerun this check.'
  end

  private

  def checked_head(pr)
    unless pr['state'] == 'open' && pr.dig('head', 'repo', 'full_name') == @repo &&
           pr.dig('head', 'ref') == @branch && pr.dig('base', 'ref') == @base &&
           @branch != pr.dig('base', 'repo', 'default_branch')
      raise 'Cannot commit to this PR branch'
    end
    head = pr.fetch('head').fetch('sha')
    if head != @original
      comparison = github("repos/#{@repo}/compare/#{@original}...#{head}?per_page=1", '--jq', '.status')
      raise 'Branch history changed. Rerun this check.' unless comparison.strip == 'ahead'
    end
    head
  end

  def blob_id(head, path)
    parts = path.split('/')
    id = head
    parts.each_with_index do |part, index|
      tree = @trees[id] ||= JSON.parse(github("repos/#{@repo}/git/trees/#{id}")).fetch('tree')
      entry = tree.find { |node| node['path'] == part }
      mode = index == parts.size - 1 ? '100644' : '040000'
      raise 'Expected an existing regular non-executable file' unless entry && entry['mode'] == mode

      id = entry.fetch('sha')
    end
    id
  end

  def blob(sha)
    @blobs[sha] ||= github("repos/#{@repo}/git/blobs/#{sha}", '-H', 'Accept: application/vnd.github.raw+json')
  end

  def commit(name, head, changes)
    additions = changes.map { |path, text| { path: path, contents: Base64.strict_encode64(text) } }
    input = { branch: { repositoryNameWithOwner: @repo, branchName: @branch },
              expectedHeadOid: head, message: { headline: "Apply #{name} review fixes" },
              fileChanges: { additions: additions } }
    body = JSON.generate(query: MUTATION, variables: { input: input })
    output, _stderr, status = Open3.capture3({ 'GH_TOKEN' => TOKEN }, 'gh', 'api', 'graphql', '--input', '-', stdin_data: body)
    return false unless status.success?

    oid = JSON.parse(output).dig('data', 'createCommitOnBranch', 'commit', 'oid')
    raise 'Missing commit ID' unless oid

    puts "Committed #{oid}"
    true
  end
end
