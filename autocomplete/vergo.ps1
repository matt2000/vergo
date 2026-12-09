# PowerShell argument completer for vergo

Register-ArgumentCompleter -Native -CommandName vergo -ScriptBlock {
  param($wordToComplete, $commandAst, $cursorPosition)

  $tokens = $commandAst.CommandElements
  $subcommands = @(
    @{ Name = 'up'; Desc = 'Write current vergo string to repo root version.txt' }
    @{ Name = 'update'; Desc = 'Write current vergo string to repo root version.txt' }
    @{ Name = 'verify'; Desc = 'Exit 1 if version.txt does not match current vergo string' }
    @{ Name = 'tag'; Desc = 'Verify clean checkout and tag HEAD with semver' }
    @{ Name = 'commit'; Desc = 'Run vergo up and commit version.txt' }
    @{ Name = 'ci'; Desc = 'Run vergo up and commit version.txt' }
    @{ Name = 'install'; Desc = 'Install vergo git hooks in current repo' }
    @{ Name = 'hooks'; Desc = 'Install vergo git hooks in current repo' }
    @{ Name = 'release'; Desc = 'Validate semver, write version.txt, commit, tag, and verify' }
    @{ Name = 'help'; Desc = 'Print usage information' }
    @{ Name = '-h'; Desc = 'Print usage information' }
    @{ Name = '--help'; Desc = 'Print usage information' }
    @{ Name = '-v'; Desc = 'Print vergo CLI version' }
    @{ Name = '--version'; Desc = 'Print vergo CLI version' }
  )

  if ($tokens.Count -le 2 -and ($tokens.Count -eq 1 -or $wordToComplete -eq $tokens[1].Value)) {
    $subcommands |
      Where-Object { $_.Name -like "$wordToComplete*" } |
      ForEach-Object {
        [System.Management.Automation.CompletionResult]::new($_.Name, $_.Name, 'ParameterValue', $_.Desc)
      }
    return
  }

  $sub = $tokens[1].Value
  if ($sub -in @('install', 'hooks')) {
    @(
      @{ Name = '-f'; Desc = 'Overwrite existing non-vergo pre-push hook' }
      @{ Name = '--force'; Desc = 'Overwrite existing non-vergo pre-push hook' }
    ) |
      Where-Object { $_.Name -like "$wordToComplete*" } |
      ForEach-Object {
        [System.Management.Automation.CompletionResult]::new($_.Name, $_.Name, 'ParameterName', $_.Desc)
      }
  }
}
