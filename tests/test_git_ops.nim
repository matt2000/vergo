import std/[strutils, unittest]
import git_ops

suite "git_ops SemVer and formatting":
  test "isValidSemver validates strict SemVer 2.0.0":
    check isValidSemver("0.0.0")
    check isValidSemver("1.2.3")
    check isValidSemver("10.20.30-alpha.1")
    check isValidSemver("1.2.3-rc.1+build.42")
    check isValidSemver("1.2.3+20130313144700")
    check isValidSemver("1.2.3-0123alpha+001")

    check not isValidSemver("")
    check not isValidSemver("v1.2.3")
    check not isValidSemver("1.2")
    check not isValidSemver("1.2.3.4")
    check not isValidSemver("01.2.3")
    check not isValidSemver("1.02.3")
    check not isValidSemver("1.2.03")
    check not isValidSemver("1.2.3-01")
    check not isValidSemver("1.2.3-")
    check not isValidSemver("1.2.3+")
    check not isValidSemver("1.2.3-alpha..1")
    check not isValidSemver("1.2.3-alpha_1")

  test "isValidSemverTag checks v{semver}":
    check isValidSemverTag("v0.1.0")
    check isValidSemverTag("v1.2.3-beta.2+exp.sha")
    check not isValidSemverTag("0.1.0")
    check not isValidSemverTag("v")
    check not isValidSemverTag("v1.2")
    check not isValidSemverTag("vv1.2.3")

  test "compareSemver handles core, huge numbers, prerelease, and build metadata":
    check compareSemver("1.0.0", "1.0.0") == 0
    check compareSemver("1.0.0+build.1", "1.0.0+build.2") == 0
    check compareSemver("1.0.0", "2.0.0") == -1
    check compareSemver("2.1.0", "2.0.9") == 1
    check compareSemver("999999999999999999999.0.0", "1000000000000000000000.0.0") == -1
    check compareSemver("1.0.0-alpha", "1.0.0") == -1
    check compareSemver("1.0.0", "1.0.0-alpha") == 1
    check compareSemver("1.0.0-1", "1.0.0-alpha") == -1
    check compareSemver("1.0.0-alpha.2", "1.0.0-alpha.10") == -1
    check compareSemver("1.0.0-alpha2", "1.0.0-alpha10") == -1
    check compareSemver("1.0.0-rc1", "1.0.0-rc2") == -1
    check compareSemver("1.0.0-alpha", "1.0.0-alpha.1") == -1

  test "highestSemverTag and shouldUpdateVersionFile":
    check highestSemverTag(@["notes", "v0.1.0", "v0.2.0-rc.1", "v0.1.9"]) == "0.2.0-rc.1"
    check highestSemverTag(@["bad", "1.0.0"]) == ""

    check shouldUpdateVersionFile("0.1.0", "0.2.0")
    check not shouldUpdateVersionFile("0.2.0", "0.2.0")
    check not shouldUpdateVersionFile("0.2.0", "0.2.0-rc.1")
    check not shouldUpdateVersionFile("0.2.0", "")
    check shouldUpdateVersionFile("invalid", "0.1.0")
    check shouldUpdateVersionFile("", "0.1.0")

  test "md5Base62 is deterministic 22-char Base62":
    let a = md5Base62("diff --git a/foo b/foo\n")
    let b = md5Base62("diff --git a/foo b/foo\n")
    let c = md5Base62("diff --git a/bar b/bar\n")
    check a.len == 22
    check a == b
    check a != c
    const Alphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    for ch in a:
      check ch in Alphabet

  test "stripBuildMetadata":
    check stripBuildMetadata("1.2.3+next-abc") == "1.2.3"
    check stripBuildMetadata("1.2.3-rc.1+dev-abc.123") == "1.2.3-rc.1"
    check stripBuildMetadata("1.2.3") == "1.2.3"

  test "formatGitVersion formats clean, untagged, branch, dirty, and prerelease states":
    let cleanMain = formatGitVersion("1.2.3+next-old", "main", "abc1234", @["v1.2.3"], false, "")
    check cleanMain.version == "1.2.3"
    check cleanMain.warning == ""

    let untaggedMain = formatGitVersion("1.2.3", "main", "abc1234", @[], false, "")
    check untaggedMain.version == "1.2.3+next-abc1234"
    check untaggedMain.warning == ""

    let featBranch = formatGitVersion("1.2.3", "feature/x", "abc1234", @["v1.2.3"], false, "")
    check featBranch.version == "1.2.3+next-abc1234"

    let dirty = formatGitVersion("1.2.3+next-old", "main", "abc1234", @["v1.2.3"], true, "diff content\n")
    check dirty.version.startsWith("1.2.3+dev-abc1234.")
    check dirty.version.len == len("1.2.3+dev-abc1234.") + 22
    check dirty.warning.len > 0

    let pre = formatGitVersion("1.2.3-rc.1", "main", "abc1234", @[], false, "")
    check pre.version == "1.2.3-rc.1+next-abc1234"

  test "git URL helpers remain functional":
    check isGitUrl("https://github.com/org/repo.git")
    check isGitUrl("git@github.com:org/repo.git")
    check not isGitUrl("local/path/repo")
    check repoNameFromUrl("https://github.com/org/repo.git") == "repo"
    check repoNameFromUrl("git@github.com:org/vergo.git") == "vergo"
    check normalizeGitUrl("https://github.com/org/repo.git/") == "https://github.com/org/repo"
