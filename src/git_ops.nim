## Git subprocess helpers for URL detection, cloning, and worktree management.

import std/[macros, os, osproc, streams, strutils]

{.push warning[Deprecated]: off.}
import std/md5
{.pop.}

const
  GitOpsSourcePath {.used.} = currentSourcePath()
  Base62Alphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

proc canonicalPathLocal(path: string): string =
  ## Resolves symlinks and normalizes path for reliable comparisons.
  if path.len == 0:
    return ""
  when nimvm:
    result = normalizedPath(path)
  else:
    try:
      result = expandFilename(path)
    except OSError:
      result = normalizedPath(absolutePath(path))
  if result.len > 1:
    result = result.strip(leading = false, trailing = true, chars = {'/', '\\'})

proc isSemverIdentChar(c: char): bool =
  c in {'0'..'9', 'A'..'Z', 'a'..'z', '-'}

proc isAllDigits(s: string): bool =
  if s.len == 0:
    return false
  for c in s:
    if c notin {'0'..'9'}:
      return false
  return true

proc isValidCorePart(part: string): bool =
  if not isAllDigits(part):
    return false
  part.len == 1 or part[0] != '0'

proc isValidDotSeparatedIdents(s: string, checkNumericLeadingZero: bool): bool =
  if s.len == 0:
    return false
  for ident in s.split('.'):
    if ident.len == 0:
      return false
    for c in ident:
      if not isSemverIdentChar(c):
        return false
    if checkNumericLeadingZero and isAllDigits(ident):
      if ident.len > 1 and ident[0] == '0':
        return false
  return true

proc isValidSemver*(s: string): bool =
  ## Validates strict SemVer 2.0.0: MAJOR.MINOR.PATCH[-PRERELEASE][+BUILD].
  if s.len == 0:
    return false
  var rest = s
  let plusIdx = rest.find('+')
  if plusIdx >= 0:
    let buildMeta = rest[plusIdx + 1 .. ^1]
    if not isValidDotSeparatedIdents(buildMeta, checkNumericLeadingZero = false):
      return false
    rest = rest[0 ..< plusIdx]

  let dashIdx = rest.find('-')
  if dashIdx >= 0:
    let preRelease = rest[dashIdx + 1 .. ^1]
    if not isValidDotSeparatedIdents(preRelease, checkNumericLeadingZero = true):
      return false
    rest = rest[0 ..< dashIdx]

  let parts = rest.split('.')
  if parts.len != 3:
    return false
  for p in parts:
    if not isValidCorePart(p):
      return false
  return true

proc isValidSemverTag*(tag: string): bool =
  ## Returns true if `tag` is of the form `v{semver}` with strict SemVer 2.0.0.
  tag.len > 1 and tag[0] == 'v' and isValidSemver(tag[1 .. ^1])

proc compareUnsignedDigits(a, b: string): int =
  let sa = a.strip(leading = true, trailing = false, chars = {'0'})
  let sb = b.strip(leading = true, trailing = false, chars = {'0'})
  if sa.len != sb.len:
    return if sa.len < sb.len: -1 else: 1
  if sa == sb:
    return 0
  return if sa < sb: -1 else: 1

proc splitNamedPreNum(ident: string): tuple[prefix: string, hasNum: bool, digits: string] =
  for prefix in ["alpha", "beta", "rc"]:
    if ident.len > prefix.len and ident.startsWith(prefix):
      let suffix = ident[prefix.len .. ^1]
      if isAllDigits(suffix):
        return (prefix, true, suffix)
  return ("", false, "")

proc comparePrerelease(a, b: string): int =
  let partsA = a.split('.')
  let partsB = b.split('.')
  let lim = min(partsA.len, partsB.len)
  for i in 0 ..< lim:
    let pa = partsA[i]
    let pb = partsB[i]
    if pa == pb:
      continue
    let numA = isAllDigits(pa)
    let numB = isAllDigits(pb)
    if numA and numB:
      return compareUnsignedDigits(pa, pb)
    if numA != numB:
      return if numA: -1 else: 1
    let namedA = splitNamedPreNum(pa)
    let namedB = splitNamedPreNum(pb)
    if namedA.hasNum and namedB.hasNum and namedA.prefix == namedB.prefix:
      let numCmp = compareUnsignedDigits(namedA.digits, namedB.digits)
      if numCmp != 0:
        return numCmp
    return if pa < pb: -1 else: 1
  if partsA.len != partsB.len:
    return if partsA.len < partsB.len: -1 else: 1
  return 0

proc splitSemverParts(v: string): tuple[core: array[3, string], pre: string] =
  var rest = v
  let plusIdx = rest.find('+')
  if plusIdx >= 0:
    rest = rest[0 ..< plusIdx]
  let dashIdx = rest.find('-')
  if dashIdx >= 0:
    result.pre = rest[dashIdx + 1 .. ^1]
    rest = rest[0 ..< dashIdx]
  let parts = rest.split('.')
  for i in 0 ..< 3:
    result.core[i] = parts[i]

proc compareSemver*(a, b: string): int =
  ## Compares two valid SemVer 2.0.0 strings, returning -1, 0, or 1.
  let pa = splitSemverParts(a)
  let pb = splitSemverParts(b)
  for i in 0 ..< 3:
    let c = compareUnsignedDigits(pa.core[i], pb.core[i])
    if c != 0:
      return c
  if pa.pre.len == 0 and pb.pre.len == 0:
    return 0
  if pa.pre.len == 0:
    return 1
  if pb.pre.len == 0:
    return -1
  return comparePrerelease(pa.pre, pb.pre)

proc highestSemverTag*(tags: seq[string]): string =
  ## Returns the highest SemVer string (without leading 'v') among `v{semver}` tags, or "".
  for raw in tags:
    let t = raw.strip()
    if isValidSemverTag(t):
      let ver = t[1 .. ^1]
      if result.len == 0 or compareSemver(ver, result) > 0:
        result = ver

proc shouldUpdateVersionFile*(currentVersion, headTagVersion: string): bool =
  ## Returns true when `headTagVersion` is a valid SemVer higher than `currentVersion`.
  if headTagVersion.len == 0 or not isValidSemver(headTagVersion):
    return false
  let cur = currentVersion.strip()
  if not isValidSemver(cur):
    return true
  return compareSemver(headTagVersion, cur) > 0

proc md5Base62*(data: string): string =
  ## Returns fixed 22-character Base62 encoding of the 128-bit MD5 digest of `data`.
  let digest = toMD5(data)
  var bytes: array[16, uint32]
  for i in 0 ..< 16:
    bytes[i] = uint32(digest[i])
  result = newString(22)
  for pos in countdown(21, 0):
    var rem: uint32 = 0
    for i in 0 ..< 16:
      let cur = (rem shl 8) or bytes[i]
      bytes[i] = cur div 62'u32
      rem = cur mod 62'u32
    result[pos] = Base62Alphabet[int(rem)]

proc stripBuildMetadata*(v: string): string =
  let plusIdx = v.find('+')
  if plusIdx >= 0: v[0 ..< plusIdx] else: v

proc formatGitVersion*(
  baseVersion, branch, shortHash: string,
  headTags: seq[string],
  isDirty: bool,
  diffOutput: string
): tuple[version: string, warning: string] =
  ## Formats the build version string and optional compiler warning from git state.
  let base = baseVersion.strip()
  if isDirty:
    let unique = md5Base62(diffOutput)
    result.version = stripBuildMetadata(base) & "+dev-" & shortHash & "." & unique
    result.warning = "Checkout has uncommitted changes; building dev version " & result.version
  else:
    var hasSemverTag = false
    for t in headTags:
      if isValidSemverTag(t.strip()):
        hasSemverTag = true
        break
    if branch == "main" and hasSemverTag:
      result.version = stripBuildMetadata(base)
      result.warning = ""
    else:
      result.version = stripBuildMetadata(base) & "+next-" & shortHash
      result.warning = ""

proc canonicalPathMaybeMissing(path: string): string =
  if path.len == 0:
    return ""
  when nimvm:
    return canonicalPathLocal(path)
  else:
    if fileExists(path) or dirExists(path):
      return canonicalPathLocal(path)
    let p = parentDir(path)
    let name = extractFilename(path)
    if p.len > 0:
      return canonicalPathLocal(p) / name
    return canonicalPathLocal(path)

proc relativePathInRepo*(repoRoot, filePath: string): string =
  ## Returns `filePath` relative to `repoRoot` using POSIX `/` separators, or "" if outside.
  if repoRoot.len == 0 or filePath.len == 0:
    return ""
  let rootCanon = canonicalPathLocal(repoRoot)
  let fileCanon = canonicalPathMaybeMissing(filePath)
  if rootCanon.len == 0 or fileCanon.len <= rootCanon.len:
    return ""
  if not fileCanon.startsWith(rootCanon):
    return ""
  let nextChar = fileCanon[rootCanon.len]
  if nextChar notin {'/', '\\'}:
    return ""
  result = fileCanon[rootCanon.len + 1 .. ^1].replace('\\', '/')

macro resolveGitVersion*(versionFile: static[string] = "version.txt", repoDir: static[string] = ""): string =
  ## Resolves version string at compile time, updating `versionFile` if HEAD has a higher `v{semver}` tag.
  let targetDir =
    if repoDir.len > 0:
      repoDir
    else:
      let callFile = instantiationInfo(-1, fullPaths = true).filename
      let callerDir =
        if callFile.len > 0:
          let absCall = if isAbsolute(callFile): callFile else: getProjectPath() / callFile
          parentDir(absCall)
        else:
          getProjectPath()
      let rootRes = gorgeEx("git -C " & quoteShell(callerDir) & " rev-parse --show-toplevel")
      if rootRes.exitCode == 0 and rootRes.output.strip().len > 0:
        rootRes.output.strip()
      else:
        callerDir

  let versionPath =
    if isAbsolute(versionFile):
      versionFile
    elif targetDir.len > 0:
      targetDir / versionFile
    else:
      versionFile

  var baseVersion = if fileExists(versionPath): readFile(versionPath).strip() else: ""

  proc gitCmd(subcmd: string): tuple[output: string, exitCode: int] =
    if targetDir.len > 0:
      gorgeEx("git -C " & quoteShell(targetDir) & " " & subcmd)
    else:
      gorgeEx("git " & subcmd)

  let hashRes = gitCmd("rev-parse --short HEAD")
  let shortHash = hashRes.output.strip()
  if hashRes.exitCode != 0 or shortHash.len == 0:
    if baseVersion.len == 0:
      error("Cannot determine version: " & versionPath & " is missing or empty and git HEAD is unavailable.")
    return newLit(baseVersion)

  let tagsRes = gitCmd("tag --points-at HEAD")
  var headTags: seq[string] = @[]
  if tagsRes.exitCode == 0:
    for line in tagsRes.output.splitLines():
      let cleaned = line.strip()
      if cleaned.len > 0:
        headTags.add(cleaned)

  let highestHeadVer = highestSemverTag(headTags)
  if shouldUpdateVersionFile(baseVersion, highestHeadVer):
    writeFile(versionPath, highestHeadVer & "\n")
    baseVersion = highestHeadVer

  if baseVersion.len == 0:
    error("Cannot determine version: " & versionPath & " is missing or empty and HEAD has no v{semver} tag.")

  let branchRes = gitCmd("rev-parse --abbrev-ref HEAD")
  let branch = if branchRes.exitCode == 0: branchRes.output.strip() else: ""

  let relVer = relativePathInRepo(targetDir, versionPath)
  let statusRes =
    if relVer.len > 0:
      gitCmd("status --porcelain --untracked-files=no -- . " & quoteShell(":(exclude)" & relVer))
    else:
      gitCmd("status --porcelain --untracked-files=no")
  let isDirty = (statusRes.exitCode == 0 and statusRes.output.strip().len > 0)

  var diffOutput = ""
  if isDirty:
    let diffRes =
      if relVer.len > 0:
        gitCmd("diff --no-color HEAD -- . " & quoteShell(":(exclude)" & relVer))
      else:
        gitCmd("diff --no-color HEAD")
    # gorgeEx strips one trailing newline from stdout; restore it for exact `git diff HEAD` MD5.
    if diffRes.exitCode == 0 and diffRes.output.len > 0:
      diffOutput = diffRes.output & "\n"

  let formatted = formatGitVersion(baseVersion, branch, shortHash, headTags, isDirty, diffOutput)
  if formatted.warning.len > 0:
    warning(formatted.warning)
  result = newLit(formatted.version)

proc gitAvailable*(): bool =
  findExe("git").len > 0

proc runGit*(args: seq[string], workingDir = ""): tuple[output: string, exitCode: int] =
  let gitBin = findExe("git")
  if gitBin.len == 0:
    return ("git executable not found on PATH", 127)
  let p = startProcess(
    gitBin,
    workingDir = workingDir,
    args = args,
    options = {poStdErrToStdOut},
  )
  # Drain stdout/stderr before waitForExit to avoid pipe deadlocks.
  result.output = p.outputStream.readAll()
  result.exitCode = p.waitForExit()
  p.close()

proc isGitUrl*(s: string): bool =
  ## Returns true if `s` looks like a git clone URL or SCP-style git remote.
  if s.len == 0:
    return false
  let lower = s.toLowerAscii()
  if lower.startsWith("http://") or lower.startsWith("https://") or
     lower.startsWith("ssh://") or lower.startsWith("git://") or
     lower.startsWith("file://"):
    return true
  if lower.endsWith(".git"):
    return true
  # SCP-style: user@host:path (no path separator before ':')
  let colonIdx = s.find(':')
  let atIdx = s.find('@')
  if colonIdx > 0 and atIdx >= 0 and atIdx < colonIdx and colonIdx + 1 < s.len:
    let beforeColon = s[0 ..< colonIdx]
    if '/' notin beforeColon and '\\' notin beforeColon:
      return true
  return false

proc repoNameFromUrl*(url: string): string =
  ## Extracts repository name from a git URL or SCP-style path.
  var cleaned = url.strip(leading = false, trailing = true, chars = {'/', '\\'})
  if cleaned.endsWith(".git"):
    cleaned = cleaned[0 .. ^5]
  cleaned = cleaned.strip(leading = false, trailing = true, chars = {'/', '\\'})
  let slashIdx = cleaned.rfind('/')
  let bslashIdx = cleaned.rfind('\\')
  let colonIdx = cleaned.rfind(':')
  let sepIdx = max(max(slashIdx, bslashIdx), colonIdx)
  if sepIdx >= 0 and sepIdx + 1 < cleaned.len:
    result = cleaned[sepIdx + 1 .. ^1]
  else:
    result = cleaned

proc normalizeGitUrl*(url: string): string =
  result = url.strip().strip(leading = false, trailing = true, chars = {'/', '\\'})
  if result.endsWith(".git"):
    result = result[0 .. ^5]
  result = result.strip(leading = false, trailing = true, chars = {'/', '\\'})

proc isGitRepo*(dir: string): bool =
  ## Returns true if `dir` is a git repo with a valid HEAD commit (ready for worktrees).
  if not (dirExists(dir / ".git") or fileExists(dir / ".git")):
    return false
  if not gitAvailable():
    return false
  let res = runGit(@["-C", dir, "rev-parse", "--verify", "HEAD"])
  result = (res.exitCode == 0)

proc gitClone*(url, destDir: string): tuple[ok: bool, err: string] =
  if not gitAvailable():
    return (false, "git is required to clone '" & url & "' but was not found on PATH")
  let parent = parentDir(destDir)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let res = runGit(@["clone", "--", url, destDir])
  if res.exitCode != 0:
    return (false, "git clone failed for '" & url & "': " & res.output.strip())
  return (true, "")

proc gitWorktreeAdd*(repoDir, destDir: string): tuple[ok: bool, err: string] =
  if not gitAvailable():
    return (false, "git is not available")
  discard runGit(@["-C", repoDir, "worktree", "prune"])
  let parent = parentDir(destDir)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let res = runGit(@["-C", repoDir, "worktree", "add", "--detach", destDir, "HEAD"])
  if res.exitCode != 0:
    return (false, "git worktree add failed for '" & repoDir & "' -> '" & destDir & "': " & res.output.strip())
  return (true, "")

proc isWorktreeOf*(destDir, repoDir: string): bool =
  ## Checks whether `destDir` is a registered git worktree of `repoDir`.
  if not fileExists(destDir / ".git"):
    return false
  if not gitAvailable():
    return false
  let res = runGit(@["-C", repoDir, "worktree", "list", "--porcelain"])
  if res.exitCode != 0:
    return false
  let targetCanon = canonicalPathLocal(destDir)
  for line in res.output.splitLines():
    if line.startsWith("worktree "):
      let wtPath = line[9 .. ^1].strip()
      if canonicalPathLocal(wtPath) == targetCanon:
        return true
  return false

proc getOriginUrl*(repoDir: string): string =
  if not gitAvailable():
    return ""
  let res = runGit(@["-C", repoDir, "config", "--get", "remote.origin.url"])
  if res.exitCode == 0:
    return res.output.strip()
  return ""

proc gitRepoRoot*(dir = ""): tuple[ok: bool, root: string, err: string] =
  ## Resolves the git repository top-level directory for `dir` (or cwd if empty).
  if not gitAvailable():
    return (false, "", "git executable not found on PATH")
  var args: seq[string] = @[]
  if dir.len > 0:
    args.add(["-C", dir])
  args.add(["rev-parse", "--show-toplevel"])
  let res = runGit(args)
  if res.exitCode != 0:
    return (false, "", "Not a git repository: " & res.output.strip())
  let root = res.output.strip()
  if root.len == 0:
    return (false, "", "Could not determine git repository root")
  return (true, root, "")

proc gitHeadShortHash*(repoDir: string): tuple[ok: bool, hash: string, err: string] =
  ## Returns the abbreviated commit hash of HEAD.
  let res = runGit(@["-C", repoDir, "rev-parse", "--short", "HEAD"])
  let h = res.output.strip()
  if res.exitCode != 0 or h.len == 0:
    return (false, "", "Git HEAD is unavailable: " & res.output.strip())
  return (true, h, "")

proc gitHeadTags*(repoDir: string): seq[string] =
  ## Returns all tags pointing at HEAD.
  let res = runGit(@["-C", repoDir, "tag", "--points-at", "HEAD"])
  if res.exitCode == 0:
    for line in res.output.splitLines():
      let cleaned = line.strip()
      if cleaned.len > 0:
        result.add(cleaned)

proc gitMergedTags*(repoDir: string, commitRef = "HEAD"): seq[string] =
  ## Returns all tags reachable from `commitRef`.
  let res = runGit(@["-C", repoDir, "tag", "--merged", commitRef])
  if res.exitCode == 0:
    for line in res.output.splitLines():
      let cleaned = line.strip()
      if cleaned.len > 0:
        result.add(cleaned)

proc gitCurrentBranch*(repoDir: string): string =
  ## Returns the current branch name (or "HEAD" if detached).
  let res = runGit(@["-C", repoDir, "rev-parse", "--abbrev-ref", "HEAD"])
  if res.exitCode == 0:
    return res.output.strip()
  return ""

proc gitIsDirty*(repoDir: string, excludePaths: seq[string] = @[]): bool =
  ## Returns true if any tracked files (excluding `excludePaths`) have uncommitted changes.
  var args = @["-C", repoDir, "status", "--porcelain", "--untracked-files=no"]
  var hasExclude = false
  for p in excludePaths:
    if p.len > 0:
      if not hasExclude:
        args.add(["--", "."])
        hasExclude = true
      args.add(":(exclude)" & p)
  let res = runGit(args)
  result = (res.exitCode == 0 and res.output.strip().len > 0)

proc gitPathStatus*(repoDir, relPath: string): string =
  ## Returns porcelain status output for `relPath`, or "" if clean/ignored.
  let res = runGit(@["-C", repoDir, "status", "--porcelain", "--", relPath])
  if res.exitCode == 0:
    return res.output.strip()
  return ""

proc gitIsTracked*(repoDir, relPath: string): bool =
  ## Returns true if `relPath` is tracked in the git index.
  let res = runGit(@["-C", repoDir, "ls-files", "--error-unmatch", "--", relPath])
  result = (res.exitCode == 0)

proc gitDiffHead*(repoDir: string, excludePaths: seq[string] = @[]): string =
  ## Returns raw `git diff --no-color HEAD` output, optionally excluding `excludePaths`.
  var args = @["-C", repoDir, "diff", "--no-color", "HEAD"]
  var hasExclude = false
  for p in excludePaths:
    if p.len > 0:
      if not hasExclude:
        args.add(["--", "."])
        hasExclude = true
      args.add(":(exclude)" & p)
  let res = runGit(args)
  if res.exitCode == 0:
    return res.output
  return ""

proc gitHooksDir*(repoDir: string): tuple[ok: bool, path: string, err: string] =
  ## Resolves the active git hooks directory (respecting `core.hooksPath` and worktrees).
  let res = runGit(@["-C", repoDir, "rev-parse", "--git-path", "hooks"])
  if res.exitCode != 0:
    return (false, "", "Failed to resolve git hooks directory: " & res.output.strip())
  let rawPath = res.output.strip()
  if rawPath.len == 0:
    return (false, "", "Git returned an empty hooks path")
  if isAbsolute(rawPath):
    return (true, rawPath, "")
  return (true, normalizedPath(repoDir / rawPath), "")

proc gitTagExists*(repoDir, tag: string): bool =
  ## Returns true if tag `tag` exists in the repository.
  let res = runGit(@["-C", repoDir, "rev-parse", "--verify", "--quiet", "refs/tags/" & tag])
  result = (res.exitCode == 0)

proc gitCreateTag*(repoDir, tag: string): tuple[ok: bool, err: string] =
  ## Creates a lightweight git tag `tag` at HEAD.
  let res = runGit(@["-C", repoDir, "tag", "--", tag])
  if res.exitCode != 0:
    return (false, "git tag failed: " & res.output.strip())
  return (true, "")

proc gitStageAndCommitFile*(repoDir, relPath, message: string): tuple[ok: bool, output: string] =
  ## Stages `relPath` and commits only `relPath` with `message`.
  let addRes = runGit(@["-C", repoDir, "add", "--", relPath])
  if addRes.exitCode != 0:
    return (false, "git add failed: " & addRes.output.strip())
  let commitRes = runGit(@["-C", repoDir, "commit", "-m", message, "--only", "--", relPath])
  if commitRes.exitCode != 0:
    return (false, "git commit failed: " & commitRes.output.strip())
  return (true, commitRes.output.strip())

proc readVersionFile*(path: string): tuple[ok: bool, version: string, err: string] =
  ## Reads `path` and ensures it contains a single non-empty line.
  if not fileExists(path):
    return (false, "", "Version file not found: " & path)
  let raw = readFile(path).replace("\r", "")
  var nonEmpty: seq[string] = @[]
  for line in raw.splitLines():
    let trimmed = line.strip()
    if trimmed.len > 0:
      nonEmpty.add(trimmed)
  if nonEmpty.len == 0:
    return (false, "", "Version file is empty: " & path)
  if nonEmpty.len > 1:
    return (false, "", "Version file must contain a single non-empty line: " & path)
  return (true, nonEmpty[0], "")
