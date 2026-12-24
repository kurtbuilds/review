Return only a JSON array of minimal, independent corrections. Each item has
"path" (matching file path), "before" (one or more consecutive, unique, exact
added lines without diff markers), and "after" (replacement lines, or an
empty string to remove them). Quote whole lines, including indentation and
list markers. Omit the final newline from both strings.
Do not edit unchanged lines. If there is no safe correction, return PASS.
