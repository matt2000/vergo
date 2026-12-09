## Vergo: Semantic VERsioning via Git Ops (library and CLI).

import std/[os, strutils]
import ./git_ops

export git_ops

proc resolveVersionFilePath(repoRoot, versionFile: string): string =
  if isAbsolute(versionFile):
    versionFile
  else:
    repoRoot / versionFile

proc computeVergo*(
  repoDir = "",
  versionFile = "version.txt"
): tuple[ok: bool, version: string, warning: string, err: string] =
  ## Computes the current Vergo version string for the git repository at `repoDir` (or cwd).
  let rootRes = gitRepoRoot(repoDir)
  if not rootRes.ok:
    return (false, "", "", rootRes.err)
  let repoRoot = rootRes.root
  let versionPath = resolveVersionFilePath(repoRoot, versionFile)

  var baseVersion = ""
  if fileExists(versionPath):
    let vf = readVersionFile(versionPath)
    if not vf.ok:
      return (false, "", "", vf.err)
    baseVersion = vf.version

  let hashRes = gitHeadShortHash(repoRoot)
  if not hashRes.ok:
    if baseVersion.len == 0:
      return (false, "", "", "Cannot determine version: " & versionPath & " is missing or empty and git HEAD is unavailable.")
    if not isValidSemver(baseVersion):
      return (false, "", "", "Invalid SemVer in version.txt: '" & baseVersion & "'")
    return (true, baseVersion, "", "")

  let shortHash = hashRes.hash
  let headTags = gitHeadTags(repoRoot)
  let highestHeadVer = highestSemverTag(headTags)
  let effectiveBase =
    if shouldUpdateVersionFile(baseVersion, highestHeadVer):
      highestHeadVer
    else:
      baseVersion

  if effectiveBase.len == 0:
    return (false, "", "", "Cannot determine version: " & versionPath & " is missing or empty and HEAD has no v{semver} tag.")
  if not isValidSemver(effectiveBase):
    return (false, "", "", "Invalid SemVer in version.txt: '" & effectiveBase & "'")

  let branch = gitCurrentBranch(repoRoot)
  let relVer = relativePathInRepo(repoRoot, versionPath)
  let excludePaths = if relVer.len > 0: @[relVer] else: @[]
  let isDirty = gitIsDirty(repoRoot, excludePaths)
  let diffOutput = if isDirty: gitDiffHead(repoRoot, excludePaths) else: ""

  let formatted = formatGitVersion(effectiveBase, branch, shortHash, headTags, isDirty, diffOutput)
  return (true, formatted.version, formatted.warning, "")

proc verifyVergo*(
  repoDir = "",
  versionFile = "version.txt"
): tuple[ok: bool, expected: string, actual: string, err: string] =
  ## Verifies that `versionFile` matches the computed Vergo string for the repository.
  let rootRes = gitRepoRoot(repoDir)
  if not rootRes.ok:
    return (false, "", "", rootRes.err)
  let repoRoot = rootRes.root
  let versionPath = resolveVersionFilePath(repoRoot, versionFile)

  let vf = readVersionFile(versionPath)
  if not vf.ok:
    return (false, "", "", vf.err)

  let comp = computeVergo(repoRoot, versionFile)
  if not comp.ok:
    return (false, "", vf.version, comp.err)

  if vf.version != comp.version:
    return (
      false,
      comp.version,
      vf.version,
      "version.txt mismatch: expected '" & comp.version & "', found '" & vf.version & "'"
    )
  return (true, comp.version, vf.version, "")

proc updateVersionFile*(
  repoDir = "",
  versionFile = "version.txt"
): tuple[ok: bool, version: string, err: string] =
  ## Computes the current Vergo string and writes it to `versionFile`.
  let rootRes = gitRepoRoot(repoDir)
  if not rootRes.ok:
    return (false, "", rootRes.err)
  let repoRoot = rootRes.root
  let comp = computeVergo(repoRoot, versionFile)
  if not comp.ok:
    return (false, "", comp.err)

  let versionPath = resolveVersionFilePath(repoRoot, versionFile)
  try:
    writeFile(versionPath, comp.version & "\n")
  except IOError as e:
    return (false, "", "Failed to write " & versionPath & ": " & e.msg)
  return (true, comp.version, "")

when isMainModule:
  const
    VergoCliVersion = resolveGitVersion(
      versionFile = "version.txt",
      repoDir = parentDir(parentDir(currentSourcePath()))
    )
    PrePushHookContent = staticRead("../.githooks/pre-push")
    UsageText = """vergo - Semantic VERsioning via Git Ops

Usage:
  vergo                      Print current vergo string for current repo
  vergo up[date]             Write current vergo string to repo root version.txt
  vergo verify               Exit 1 if version.txt does not match current vergo string
  vergo tag                  Verify clean main checkout and tag HEAD with v<semver>
  vergo (commit|ci)          Run `vergo up` and commit version.txt
  vergo (install|hooks) [-f] Install the vergo pre-push git hook in the current repo
  vergo release <semver>     Validate <semver>, write version.txt, commit, tag, and verify
  vergo (help|-h|--help)     Print this help message
  vergo (-v|--version)       Print vergo CLI version"""

  proc fail(msg: string) {.noreturn.} =
    stderr.writeLine("vergo: " & msg)
    quit(1)

  proc requireNoExtraArgs(args: seq[string], cmd: string) =
    if args.len > 0:
      fail("unexpected argument(s) for '" & cmd & "': " & args.join(" "))

  proc cmdPrint() =
    let res = computeVergo()
    if not res.ok:
      fail(res.err)
    echo res.version

  proc cmdUpdate() =
    let res = updateVersionFile()
    if not res.ok:
      fail(res.err)
    echo res.version

  proc cmdVerify() =
    let res = verifyVergo()
    if not res.ok:
      fail(res.err)

  proc cmdCommit() =
    let rootRes = gitRepoRoot()
    if not rootRes.ok:
      fail(rootRes.err)
    let repoRoot = rootRes.root
    let upRes = updateVersionFile(repoRoot)
    if not upRes.ok:
      fail(upRes.err)
    let commitRes = gitStageAndCommitFile(repoRoot, "version.txt", "version update")
    if not commitRes.ok:
      fail(commitRes.output)
    if commitRes.output.len > 0:
      echo commitRes.output

  proc cmdTag() =
    let rootRes = gitRepoRoot()
    if not rootRes.ok:
      fail(rootRes.err)
    let repoRoot = rootRes.root

    let hashRes = gitHeadShortHash(repoRoot)
    if not hashRes.ok:
      fail(hashRes.err)

    let branch = gitCurrentBranch(repoRoot)
    if branch != "main":
      fail("cannot tag on branch '" & branch & "'; switch to 'main' first")

    if gitIsDirty(repoRoot):
      fail("working tree has uncommitted changes; commit or stash changes before tagging")

    if not gitIsTracked(repoRoot, "version.txt"):
      fail("version.txt must be tracked and committed before tagging")
    if gitPathStatus(repoRoot, "version.txt").len > 0:
      fail("version.txt has uncommitted changes; commit version.txt before tagging")

    let vf = readVersionFile(repoRoot / "version.txt")
    if not vf.ok:
      fail(vf.err)
    let ver = vf.version
    if not isValidSemver(ver):
      fail("version.txt contains invalid SemVer: '" & ver & "'")
    if '+' in ver:
      fail("version.txt contains build metadata ('" & ver & "'); commit a release SemVer before tagging")

    let highestHeadVer = highestSemverTag(gitHeadTags(repoRoot))
    if highestHeadVer.len > 0 and compareSemver(highestHeadVer, ver) > 0:
      fail("HEAD already has higher SemVer tag 'v" & highestHeadVer & "' than version.txt '" & ver & "'")

    let tagName = "v" & ver
    if gitTagExists(repoRoot, tagName):
      fail("tag '" & tagName & "' already exists")

    let tagRes = gitCreateTag(repoRoot, tagName)
    if not tagRes.ok:
      fail(tagRes.err)

    let verifyRes = verifyVergo(repoRoot)
    if not verifyRes.ok:
      fail("post-tag verification failed: " & verifyRes.err)

    echo "Tagged HEAD with " & tagName

  proc cmdRelease(args: seq[string]) =
    if args.len != 1:
      fail("usage: vergo release <semver>")
    let semver = args[0].strip()
    if semver.len > 1 and semver[0] == 'v' and isValidSemver(semver[1 .. ^1]):
      fail("invalid SemVer '" & semver & "': omit the leading 'v' (use '" & semver[1 .. ^1] & "')")
    if not isValidSemver(semver):
      fail("invalid SemVer '" & semver & "'")
    if '+' in semver:
      fail("release SemVer must not include build metadata ('+'): '" & semver & "'")

    let rootRes = gitRepoRoot()
    if not rootRes.ok:
      fail(rootRes.err)
    let repoRoot = rootRes.root

    let hashRes = gitHeadShortHash(repoRoot)
    if not hashRes.ok:
      fail(hashRes.err)

    let branch = gitCurrentBranch(repoRoot)
    if branch != "main":
      fail("cannot release on branch '" & branch & "'; switch to 'main' first")

    if gitIsDirty(repoRoot, @["version.txt"]):
      fail("working tree has uncommitted changes outside version.txt; commit or stash them before releasing")

    let tagName = "v" & semver
    if gitTagExists(repoRoot, tagName):
      fail("tag '" & tagName & "' already exists")

    let highestMerged = highestSemverTag(gitMergedTags(repoRoot, "HEAD"))
    if highestMerged.len > 0 and compareSemver(semver, highestMerged) <= 0:
      fail("release version '" & semver & "' must be greater than existing merged tag 'v" & highestMerged & "'")

    let versionPath = repoRoot / "version.txt"
    try:
      writeFile(versionPath, semver & "\n")
    except IOError as e:
      fail("failed to write " & versionPath & ": " & e.msg)

    if not gitIsTracked(repoRoot, "version.txt") or gitPathStatus(repoRoot, "version.txt").len > 0:
      let commitRes = gitStageAndCommitFile(repoRoot, "version.txt", "release " & semver)
      if not commitRes.ok:
        fail(commitRes.output)

    let tagRes = gitCreateTag(repoRoot, tagName)
    if not tagRes.ok:
      fail(tagRes.err)

    let verifyRes = verifyVergo(repoRoot)
    if not verifyRes.ok:
      fail("post-release verification failed: " & verifyRes.err)

    echo "Released " & tagName

  proc cmdHooks(args: seq[string]) =
    var force = false
    for a in args:
      if a in ["-f", "--force"]:
        force = true
      else:
        fail("unknown option for hooks: " & a)

    let rootRes = gitRepoRoot()
    if not rootRes.ok:
      fail(rootRes.err)
    let repoRoot = rootRes.root

    let hooksRes = gitHooksDir(repoRoot)
    if not hooksRes.ok:
      fail(hooksRes.err)
    let hooksDir = hooksRes.path
    if not dirExists(hooksDir):
      createDir(hooksDir)

    let hookPath = hooksDir / "pre-push"
    let hookPerms = {
      fpUserRead, fpUserWrite, fpUserExec,
      fpGroupRead, fpGroupExec,
      fpOthersRead, fpOthersExec
    }
    if fileExists(hookPath):
      let existing = readFile(hookPath)
      if existing == PrePushHookContent:
        setFilePermissions(hookPath, hookPerms)
        echo "vergo pre-push hook is already up to date at " & hookPath
        return
      if not force and "# Managed by vergo" notin existing and "pre-push: blocked push to main" notin existing:
        fail("existing non-vergo hook at " & hookPath & "; re-run with --force to overwrite")

    try:
      writeFile(hookPath, PrePushHookContent)
      setFilePermissions(hookPath, hookPerms)
    except OSError as e:
      fail("failed to install pre-push hook at " & hookPath & ": " & e.msg)
    except IOError as e:
      fail("failed to install pre-push hook at " & hookPath & ": " & e.msg)

    echo "Installed vergo pre-push hook to " & hookPath

  proc main() =
    let params = commandLineParams()
    if params.len == 0:
      cmdPrint()
      return

    let sub = params[0]
    let rest = if params.len > 1: params[1 .. ^1] else: @[]
    case sub
    of "up", "update":
      requireNoExtraArgs(rest, sub)
      cmdUpdate()
    of "verify":
      requireNoExtraArgs(rest, sub)
      cmdVerify()
    of "tag":
      requireNoExtraArgs(rest, sub)
      cmdTag()
    of "commit", "ci":
      requireNoExtraArgs(rest, sub)
      cmdCommit()
    of "install", "hooks":
      cmdHooks(rest)
    of "release":
      cmdRelease(rest)
    of "help", "-h", "--help":
      requireNoExtraArgs(rest, sub)
      echo UsageText
    of "-v", "--version":
      requireNoExtraArgs(rest, sub)
      echo "vergo " & VergoCliVersion
    else:
      stderr.writeLine("vergo: unknown command '" & sub & "'")
      stderr.writeLine("Run 'vergo --help' for usage.")
      quit(1)

  main()
