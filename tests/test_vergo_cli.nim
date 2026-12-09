import std/[os, osproc, streams, strutils, times, unittest]
import git_ops

const
  RepoRoot = parentDir(parentDir(currentSourcePath()))
  VergoBin = RepoRoot / "dist" / "vergo"

proc ensureVergoBuilt() =
  if not fileExists(VergoBin):
    createDir(RepoRoot / "dist")
    let res = execCmdEx("nim c -d:release -o:" & quoteShell(VergoBin) & " " & quoteShell(RepoRoot / "src" / "vergo.nim"))
    doAssert res.exitCode == 0, "Failed to build vergo binary: " & res.output

proc runBin(binPath: string, args: seq[string], workingDir: string, envExtra: seq[(string, string)] = @[]): tuple[stdoutText, stderrText: string, exitCode: int] =
  let p = startProcess(
    binPath,
    workingDir = workingDir,
    args = args,
    options = {}
  )
  # Use custom env only when requested
  if envExtra.len > 0:
    p.close()
    var cmdParts = @[quoteShell(binPath)]
    for a in args:
      cmdParts.add(quoteShell(a))
    var envPrefix = ""
    for (k, v) in envExtra:
      envPrefix &= k & "=" & quoteShell(v) & " "
    let combined = "cd " & quoteShell(workingDir) & " && " & envPrefix & cmdParts.join(" ")
    let res = execCmdEx(combined)
    return (res.output, "", res.exitCode)
  result.stdoutText = p.outputStream.readAll()
  result.stderrText = p.errorStream.readAll()
  result.exitCode = p.waitForExit()
  p.close()

proc runVergo(args: seq[string], workingDir: string): tuple[stdoutText, stderrText: string, exitCode: int] =
  runBin(VergoBin, args, workingDir)

proc gitMust(dir: string, args: seq[string]): string =
  let res = runGit(@["-C", dir] & args)
  doAssert res.exitCode == 0, "git " & args.join(" ") & " failed in " & dir & ": " & res.output
  res.output.strip()

proc createTempRepo(prefix: string): string =
  let stamp = $getTime().toUnix() & "_" & $epochTime().int64 & "_" & prefix
  result = getTempDir() / ("vergo_test_" & stamp)
  if dirExists(result):
    removeDir(result)
  createDir(result)
  discard gitMust(result, @["init", "-b", "main"])
  discard gitMust(result, @["config", "user.name", "Vergo Test"])
  discard gitMust(result, @["config", "user.email", "vergo@example.com"])
  writeFile(result / "README.md", "# test\n")
  writeFile(result / "version.txt", "0.1.0\n")
  discard gitMust(result, @["add", "README.md", "version.txt"])
  discard gitMust(result, @["commit", "-m", "initial commit"])

ensureVergoBuilt()

suite "vergo CLI end-to-end":
  test "help, --help, -h, -v, --version, and unknown command":
    for hArg in @["help", "-h", "--help"]:
      let r = runVergo(@[hArg], RepoRoot)
      check r.exitCode == 0
      check "Usage:" in r.stdoutText

    for vArg in @["-v", "--version"]:
      let r = runVergo(@[vArg], RepoRoot)
      check r.exitCode == 0
      check r.stdoutText.strip().startsWith("vergo ")

    let bad = runVergo(@["nonexistent-cmd"], RepoRoot)
    check bad.exitCode == 1
    check "unknown command" in bad.stderrText

  test "vergo string computation across git states and subdirectories":
    let repo = createTempRepo("states")
    try:
      let shortHash = gitMust(repo, @["rev-parse", "--short", "HEAD"])

      # Clean untagged main -> +next-<hash>
      let untagged = runVergo(@[], repo)
      check untagged.exitCode == 0
      check untagged.stdoutText.strip() == "0.1.0+next-" & shortHash

      # Subdirectory invocation works identically
      createDir(repo / "sub" / "nested")
      let subRes = runVergo(@[], repo / "sub" / "nested")
      check subRes.exitCode == 0
      check subRes.stdoutText.strip() == untagged.stdoutText.strip()

      # Tagged main -> exact semver
      discard gitMust(repo, @["tag", "v0.1.0"])
      let tagged = runVergo(@[], repo)
      check tagged.exitCode == 0
      check tagged.stdoutText.strip() == "0.1.0"

      # Modified version.txt alone does NOT make checkout dirty for vergo string
      writeFile(repo / "version.txt", "0.1.0+stale\n")
      let verMod = runVergo(@[], repo)
      check verMod.exitCode == 0
      check verMod.stdoutText.strip() == "0.1.0"

      # Dirty tracked file -> +dev-<hash>.<22-char base62>
      writeFile(repo / "README.md", "# modified\n")
      let dirty = runVergo(@[], repo)
      check dirty.exitCode == 0
      let dirtyStr = dirty.stdoutText.strip()
      check dirtyStr.startsWith("0.1.0+dev-" & shortHash & ".")
      check dirtyStr.len == len("0.1.0+dev-" & shortHash & ".") + 22

      # Restore and test non-main branch with tag
      discard gitMust(repo, @["checkout", "--", "README.md", "version.txt"])
      discard gitMust(repo, @["checkout", "-b", "feature/demo"])
      let feat = runVergo(@[], repo)
      check feat.exitCode == 0
      check feat.stdoutText.strip() == "0.1.0+next-" & shortHash
    finally:
      removeDir(repo)

  test "vergo up, update, and verify":
    let repo = createTempRepo("up_verify")
    try:
      let shortHash = gitMust(repo, @["rev-parse", "--short", "HEAD"])
      let expected = "0.1.0+next-" & shortHash

      # Initially version.txt has 0.1.0 -> verify fails
      let v1 = runVergo(@["verify"], repo)
      check v1.exitCode == 1
      check "mismatch" in v1.stderrText

      # vergo up writes expected string and is idempotent
      let up1 = runVergo(@["up"], repo)
      check up1.exitCode == 0
      check up1.stdoutText.strip() == expected
      check readFile(repo / "version.txt").strip() == expected

      let v2 = runVergo(@["verify"], repo)
      check v2.exitCode == 0

      let up2 = runVergo(@["update"], repo)
      check up2.exitCode == 0
      check up2.stdoutText.strip() == expected
      check runVergo(@["verify"], repo).exitCode == 0

      # Missing or multi-line version.txt fails verify
      writeFile(repo / "version.txt", expected & "\nextra\n")
      let vMulti = runVergo(@["verify"], repo)
      check vMulti.exitCode == 1

      removeFile(repo / "version.txt")
      let vMissing = runVergo(@["verify"], repo)
      check vMissing.exitCode == 1
    finally:
      removeDir(repo)

  test "vergo commit and ci commit only version.txt":
    let repo = createTempRepo("commit_ci")
    try:
      # Make another file modified AND staged to ensure `--only -- version.txt` leaves it untouched
      writeFile(repo / "README.md", "# staged change\n")
      discard gitMust(repo, @["add", "README.md"])

      let ciRes = runVergo(@["commit"], repo)
      check ciRes.exitCode == 0

      let lastMsg = gitMust(repo, @["log", "-1", "--pretty=%s"])
      check lastMsg == "version update"

      let committedFiles = gitMust(repo, @["show", "--name-only", "--pretty="])
      check committedFiles == "version.txt"

      # README.md remains staged in index
      let statusOut = gitMust(repo, @["status", "--porcelain"])
      check "M  README.md" in statusOut

      # Also test `ci` alias when version.txt is initially untracked
      discard gitMust(repo, @["reset", "HEAD", "--", "README.md"])
      discard gitMust(repo, @["checkout", "--", "README.md"])
      discard gitMust(repo, @["rm", "version.txt"])
      discard gitMust(repo, @["commit", "-m", "drop version.txt"])
      discard gitMust(repo, @["tag", "v0.2.0"])
      let ciAlias = runVergo(@["ci"], repo)
      check ciAlias.exitCode == 0
      check readFile(repo / "version.txt").strip() == "0.2.0"
      check gitMust(repo, @["log", "-1", "--pretty=%s"]) == "version update"
    finally:
      removeDir(repo)

  test "vergo tag validation and success":
    let repo = createTempRepo("tag_cmd")
    try:
      # Fail when checkout has dirty file (even version.txt)
      writeFile(repo / "version.txt", "0.2.0\n")
      let dirtyVer = runVergo(@["tag"], repo)
      check dirtyVer.exitCode == 1
      check "uncommitted changes" in dirtyVer.stderrText

      # Commit a +next- version -> tag must fail because of build metadata
      discard gitMust(repo, @["checkout", "--", "version.txt"])
      check runVergo(@["commit"], repo).exitCode == 0
      let buildMeta = runVergo(@["tag"], repo)
      check buildMeta.exitCode == 1
      check "build metadata" in buildMeta.stderrText

      # Commit clean release semver -> tag succeeds
      writeFile(repo / "version.txt", "0.2.0\n")
      discard gitMust(repo, @["add", "version.txt"])
      discard gitMust(repo, @["commit", "-m", "prepare 0.2.0"])
      let okTag = runVergo(@["tag"], repo)
      check okTag.exitCode == 0
      check gitMust(repo, @["tag", "-l", "v0.2.0"]) == "v0.2.0"
      check runVergo(@["verify"], repo).exitCode == 0

      # Duplicate tag fails
      let dupTag = runVergo(@["tag"], repo)
      check dupTag.exitCode == 1
      check "already exists" in dupTag.stderrText

      # Non-main branch fails
      discard gitMust(repo, @["checkout", "-b", "dev"])
      let nonMain = runVergo(@["tag"], repo)
      check nonMain.exitCode == 1
      check "main" in nonMain.stderrText
    finally:
      removeDir(repo)

  test "vergo release validation and end-to-end flow":
    let repo = createTempRepo("release_cmd")
    try:
      # Invalid inputs fail without modifying version.txt
      check runVergo(@["release"], repo).exitCode == 1
      check runVergo(@["release", "v0.2.0"], repo).exitCode == 1
      check runVergo(@["release", "0.2.0+meta"], repo).exitCode == 1
      check runVergo(@["release", "not-semver"], repo).exitCode == 1
      check readFile(repo / "version.txt").strip() == "0.1.0"

      # Dirty unrelated file fails without modifying version.txt
      writeFile(repo / "README.md", "# dirty\n")
      let dirtyFail = runVergo(@["release", "0.2.0"], repo)
      check dirtyFail.exitCode == 1
      check readFile(repo / "version.txt").strip() == "0.1.0"
      discard gitMust(repo, @["checkout", "--", "README.md"])

      # Successful release
      let rel1 = runVergo(@["release", "0.2.0"], repo)
      check rel1.exitCode == 0
      check readFile(repo / "version.txt").strip() == "0.2.0"
      check gitMust(repo, @["tag", "-l", "v0.2.0"]) == "v0.2.0"
      check runVergo(@["verify"], repo).exitCode == 0

      # Lower or equal release fails
      check runVergo(@["release", "0.2.0"], repo).exitCode == 1
      check runVergo(@["release", "0.1.9"], repo).exitCode == 1

      # Prerelease then higher release
      let relPre = runVergo(@["release", "0.3.0-rc.1"], repo)
      check relPre.exitCode == 0
      check gitMust(repo, @["tag", "-l", "v0.3.0-rc.1"]) == "v0.3.0-rc.1"

      let relFinal = runVergo(@["release", "0.3.0"], repo)
      check relFinal.exitCode == 0
      check gitMust(repo, @["tag", "-l", "v0.3.0"]) == "v0.3.0"

      # Non-main fails
      discard gitMust(repo, @["checkout", "-b", "topic"])
      check runVergo(@["release", "0.4.0"], repo).exitCode == 1
    finally:
      removeDir(repo)

  test "vergo hooks/install and pre-push enforcement":
    let repo = createTempRepo("hooks_cmd")
    let remote = getTempDir() / ("vergo_remote_" & $getTime().toUnix() & "_" & $epochTime().int64 & ".git")
    try:
      # Install via `hooks`
      let h1 = runVergo(@["hooks"], repo)
      check h1.exitCode == 0
      let hookPath = repo / ".git" / "hooks" / "pre-push"
      check fileExists(hookPath)
      check fpUserExec in getFilePermissions(hookPath)

      # Idempotent re-run
      let h2 = runVergo(@["install"], repo)
      check h2.exitCode == 0
      check "already up to date" in h2.stdoutText

      # Refuses overwriting custom hook without --force, overwrites with --force
      writeFile(hookPath, "#!/usr/bin/env sh\necho custom\n")
      let hRefuse = runVergo(@["hooks"], repo)
      check hRefuse.exitCode == 1
      check "--force" in hRefuse.stderrText

      let hForce = runVergo(@["hooks", "--force"], repo)
      check hForce.exitCode == 0

      # Respects core.hooksPath
      let customHooks = repo / "custom_hooks"
      discard gitMust(repo, @["config", "core.hooksPath", "custom_hooks"])
      let hCustom = runVergo(@["hooks"], repo)
      check hCustom.exitCode == 0
      check fileExists(customHooks / "pre-push")

      # End-to-end git push blocked without matching tag, allowed after release
      createDir(remote)
      discard gitMust(remote, @["init", "--bare"])
      discard gitMust(repo, @["remote", "add", "origin", remote])

      let pushBlocked = runGit(@["-C", repo, "push", "-u", "origin", "main"])
      check pushBlocked.exitCode != 0
      check "pre-push: blocked push to main" in pushBlocked.output

      check runVergo(@["release", "0.2.0"], repo).exitCode == 0
      let pushOk = runGit(@["-C", repo, "push", "--follow-tags", "-u", "origin", "main"])
      check pushOk.exitCode == 0
    finally:
      removeDir(repo)
      if dirExists(remote):
        removeDir(remote)

  test "resolveGitVersion compile-time macro matches CLI on external repo":
    let repo = createTempRepo("macro_e2e")
    try:
      let consumer = repo / "consumer.nim"
      writeFile(consumer, """
import vergo
const Ver = resolveGitVersion()
echo Ver
""")
      let outBin = repo / "consumer_bin"

      proc compileAndRun(): string =
        let comp = execCmdEx("nim c --hints:off --warnings:off --path:" & quoteShell(RepoRoot / "src") & " -o:" & quoteShell(outBin) & " " & quoteShell(consumer))
        doAssert comp.exitCode == 0, "consumer compile failed: " & comp.output
        let runRes = execCmdEx(quoteShell(outBin))
        doAssert runRes.exitCode == 0
        runRes.output.strip()

      # Clean untagged
      check compileAndRun() == runVergo(@[], repo).stdoutText.strip()

      # Clean tagged
      discard gitMust(repo, @["tag", "v0.1.0"])
      check compileAndRun() == "0.1.0"

      # Modified version.txt only (should remain 0.1.0!)
      writeFile(repo / "version.txt", "0.1.0+stale\n")
      check compileAndRun() == "0.1.0"

      # Dirty tracked file (macro and CLI must produce identical dev+md5 string)
      writeFile(repo / "README.md", "# dirty macro test\n")
      check compileAndRun() == runVergo(@[], repo).stdoutText.strip()
    finally:
      removeDir(repo)

  test "install.sh installs binary or updates rc and autocomplete":
    let tmpBase = getTempDir() / ("vergo_install_test_" & $getTime().toUnix() & "_" & $epochTime().int64)
    try:
      # Case 1: $HOME/bin on PATH
      let home1 = tmpBase / "home1"
      createDir(home1 / "bin")
      let env1 = @[
        ("HOME", home1),
        ("PATH", home1 / "bin:" & getEnv("PATH")),
        ("SHELL", "/bin/zsh")
      ]
      let r1 = runBin(RepoRoot / "install.sh", @[], RepoRoot, env1)
      check r1.exitCode == 0
      check fileExists(home1 / "bin" / "vergo")
      check fileExists(home1 / ".zsh" / "completions" / "_vergo")
      check fileExists(home1 / ".zshrc")

      # Case 2: fallback to ~/.zshrc when ~/bin and ~/.bin not on PATH (idempotent)
      let home2 = tmpBase / "home2"
      createDir(home2)
      let env2 = @[
        ("HOME", home2),
        ("PATH", "/usr/bin:/bin"),
        ("SHELL", "/bin/zsh")
      ]
      let r2a = runBin(RepoRoot / "install.sh", @[], RepoRoot, env2)
      check r2a.exitCode == 0
      let rcContentA = readFile(home2 / ".zshrc")
      check (RepoRoot / "dist") in rcContentA
      let r2b = runBin(RepoRoot / "install.sh", @[], RepoRoot, env2)
      check r2b.exitCode == 0
      check readFile(home2 / ".zshrc") == rcContentA

      # Case 3: bash rc + bash autocomplete
      let home3 = tmpBase / "home3"
      createDir(home3)
      let env3 = @[
        ("HOME", home3),
        ("PATH", "/usr/bin:/bin"),
        ("SHELL", "/bin/bash")
      ]
      let r3 = runBin(RepoRoot / "install.sh", @[], RepoRoot, env3)
      check r3.exitCode == 0
      check fileExists(home3 / ".bashrc")
      check (RepoRoot / "dist") in readFile(home3 / ".bashrc")
      check fileExists(home3 / ".local" / "share" / "bash-completion" / "completions" / "vergo")
    finally:
      if dirExists(tmpBase):
        removeDir(tmpBase)
