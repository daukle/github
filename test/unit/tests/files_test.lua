local files = daukle.require("lib/files")
local expect = daukle.require("tests/expect")

local LINUX = { os = "linux", arch = "x86_64" }
local WINDOWS = { os = "windows", arch = "x86_64" }

local function read(declared, host, key)
  return files.read{ publisher = "publish.github-release", key = key or "files", declared = declared,
                     version = "1.2.0", host = host or LINUX, directory = "build/daukle/java" }
end

local function reads(path, wanted, host)
  return { name = "reads " .. path, check = function()
    local found, problem = read({ path }, host)
    if problem ~= nil then return problem end
    return expect.equal(found[1], wanted)
  end }
end

local function refuses(name, declared, needle, key, host)
  return { name = "refuses " .. name, check = function()
    local _, problem = read(declared, host, key)
    return expect.contains(problem, needle)
  end }
end

return {
  reads("app-{version}-{os}-{arch}.jar",
        { path = "app-1.2.0-linux-x86_64.jar", name = "app-1.2.0-linux-x86_64.jar",
          in_project = "build/daukle/java/app-1.2.0-linux-x86_64.jar", owner = "linux x86_64" }),
  reads("libs/app.jar", { path = "libs/app.jar", name = "app.jar",
                          in_project = "build/daukle/java/libs/app.jar", owner = "linux x86_64" }),
  reads("./app.jar", { path = "./app.jar", name = "app.jar",
                       in_project = "build/daukle/java/app.jar", owner = "linux x86_64" }),
  reads("../../../daukle.toml", { path = "../../../daukle.toml", name = "daukle.toml",
                                  in_project = "daukle.toml", owner = "linux x86_64" }),
  reads("libs\\app.jar", { path = "libs\\app.jar", name = "app.jar",
                           in_project = "build/daukle/java/libs/app.jar", owner = "windows x86_64" }, WINDOWS),
  { name = "gives a file of once to every host", check = function()
    local found, problem = read({ "SUMS-{version}" }, LINUX, "once")
    if problem ~= nil then return problem end
    return expect.equal({ found[1].path, found[1].owner }, { "SUMS-1.2.0", "all hosts" })
  end },
  { name = "keeps a version that looks like a placeholder", check = function()
    local found = files.read{ publisher = "p", key = "files", declared = { "a-{version}" }, version = "{os}%1",
                              host = LINUX, directory = "d" }
    return expect.equal(found[1].path, "a-{os}%1")
  end },
  refuses("an unknown placeholder", { "app-{platform}.jar" },
          'there is no {platform}: this list takes {version}, {os} and {arch}'),
  refuses("a host in once", { "app-{os}.jar" }, "there is no {os}: this list takes {version}", "once"),
  refuses("a glob", { "*.jar" }, "there are no globs here"),
  refuses("an empty list", {}, 'naming at least one file to upload'),
  refuses("an empty once", {}, 'publish.github-release.once names no file', "once"),
  refuses("a once that is no list", "daukle.toml", 'publish.github-release.once names no file', "once"),
  refuses("a member that is no path", { "a", 7 }, "publish.github-release.files[2] must be a file path"),
  refuses("a label", { "app.jar#Application" }, 'holds "app.jar#Application"'),
  refuses("a path above the project", { "../../../../app.jar" }, "outside the project"),
  refuses("a path from the root", { "/tmp/app.jar" }, "outside the project"),
  refuses("a path on a drive", { "C:\\app.jar" }, "outside the project", "files", WINDOWS),
  { name = "refuses one name for two files", check = function()
    local first = read({ "a/app.jar" })
    local second = read({ "b/app.jar" }, LINUX, "once")
    return expect.contains(files.repeated_name("publish.github-release", { first, second }),
                           'names two files "app.jar"')
  end },
  { name = "accepts two names", check = function()
    return files.repeated_name("p", { read({ "a.jar", "b.jar" }) })
  end },
}
