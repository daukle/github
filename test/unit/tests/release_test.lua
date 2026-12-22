local release = daukle.require("lib/release")
local github = daukle.require("tests/fake_github")
local expect = daukle.require("tests/expect")

local PATH = "repos/example/greeter/releases"
local LOOK = 'api --paginate ' .. PATH .. '?per_page=100 --jq .[] | select(.tag_name == "1.0.0") | '
             .. release.FIELDS .. " | tojson"
local LOOKS = release.LOOKS

local function create(title)
  return "api --method POST " .. PATH .. " -f tag_name=1.0.0 -f name=" .. title
         .. " -f body=a note -F draft=true --jq .id"
end

local function upload(id, name, label)
  return "api --method POST https://uploads.github.com/" .. PATH .. "/" .. id .. "/assets?name=" .. name .. "&label="
         .. label .. " --input out/" .. name .. " --header Content-Type: application/octet-stream --silent"
end

local function on(method, what) return "api --method " .. method .. " " .. PATH .. "/" .. what end

local function file(name, owner)
  return { path = "out/" .. name, name = name, owner = owner or "linux x86_64", digest = "of out/" .. name }
end

local function asset(name, owner, digest)
  return { id = 7, name = name, label = owner and name .. " (" .. owner .. ")" or "",
           digest = "sha256:" .. (digest or "of out/" .. name) }
end

local function published(assets, id) return { id = id or 1, title = "", isDraft = false, assets = assets or {} } end

local function held(assets, id) return { id = id or 1, title = "", isDraft = true, assets = assets or {} } end

local function opened_by(host, assets, id)
  return { id = id or 1, title = "1.0.0 (" .. host .. ")", isDraft = true, assets = assets or {} }
end

local function publish(fake, step, files, once)
  return release.publish{ gh = fake, repo = "example/greeter", tag = "1.0.0", notes = "a note",
                          host = "linux x86_64", step = step, files = files or { file("a.jar") }, once = once or {} }
end

local function labels(found)
  local list = {}
  for index, one in ipairs(found.assets) do list[index] = one.label end
  table.sort(list)
  return table.concat(list, ",")
end

local function case(name, check) return { name = name, check = check } end

return {
  case("alone: fills a draft and publishes it", function()
    local fake = github.new{}
    return publish(fake) or expect.equal(fake.calls, {
      LOOK, create("1.0.0 (linux x86_64)"), LOOK, upload(101, "a.jar", "a.jar%20%28linux%20x86_64%29"), LOOK,
      on("PATCH", "101 -F draft=false --silent -f name="), LOOK })
      or expect.equal(fake.releases[1].isDraft, false) or expect.equal(fake.releases[1].title, "")
  end),
  case("alone: adds a file to a release", function()
    local fake = github.new{ releases = { published{ asset("b.jar") } } }
    return publish(fake) or expect.equal(fake.calls, {
      LOOK, upload(1, "a.jar", "a.jar%20%28linux%20x86_64%29"), LOOK })
  end),
  case("alone: replaces its own file and one that says no host", function()
    local own, unlabelled = asset("a.jar", "linux x86_64", "old"), asset("b.jar", nil, "old")
    unlabelled.id = 8
    local fake = github.new{ releases = { published{ own, unlabelled } } }
    return publish(fake, nil, { file("a.jar"), file("b.jar") }) or expect.equal(fake.calls, {
      LOOK, on("DELETE", "assets/7 --silent"), upload(1, "a.jar", "a.jar%20%28linux%20x86_64%29"),
      on("DELETE", "assets/8 --silent"), upload(1, "b.jar", "b.jar%20%28linux%20x86_64%29"), LOOK })
  end),
  case("alone: finds its own file under the name GitHub gave it", function()
    local renamed = asset("b c.jar", "linux x86_64", "old")
    renamed.name = "b.c.jar"
    local fake = github.new{ releases = { published{ renamed } } }
    return publish(fake, nil, { file("b c.jar") }) or expect.equal(fake.calls[2], on("DELETE", "assets/7 --silent"))
  end),
  case("alone: uploads once too, since no close follows", function()
    local fake = github.new{}
    return publish(fake, nil, nil, { file("daukle.toml", "all hosts") })
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64),daukle.toml (all hosts)")
  end),
  case("alone: adds to a draft a person holds back and does not publish it", function()
    local fake = github.new{ releases = { held() } }
    return publish(fake) or expect.equal(fake.releases[1].isDraft, true)
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
  end),
  case("alone: publishes the draft its own failed run left", function()
    local fake = github.new{ releases = { opened_by("linux x86_64", { asset("b.jar", "macos aarch64") }) } }
    return publish(fake) or expect.equal(fake.releases[1].isDraft, false)
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64),b.jar (macos aarch64)")
  end),
  case("alone: creates nothing when it cannot look", function()
    local fake = github.new{ answers = { github.answer(1, "", "gh: HTTP 502") } }
    return expect.equal(publish(fake), "could not list the releases on example/greeter. gh: HTTP 502")
      or expect.equal(#fake.calls, 1)
  end),
  case("alone: reports a failed create in gh's words", function()
    local fake = github.new{ answers = { [2] = github.answer(1, "", "gh: Repository is empty. (HTTP 422)") } }
    return expect.contains(publish(fake), "Repository is empty.") or expect.equal(#fake.calls, 2)
  end),
  case("alone: quotes a tag inside the filter", function()
    local fake = github.new{}
    release.publish{ gh = fake, repo = "example/greeter", tag = 'a"b', notes = "n", host = "linux x86_64",
                     step = "open", files = {}, once = {} }
    return expect.contains(fake.calls[1], '.tag_name == "a\\"b"')
  end),

  case("the race: leaves the oldest draft to its host and removes its own", function()
    local fake = github.new{ before = { [2] = function(self) self.releases[1] = opened_by("macos aarch64") end } }
    return publish(fake) or expect.equal(fake.calls[4], on("DELETE", "101 --silent"))
      or expect.equal(#fake.releases, 1) or expect.equal(fake.releases[1].isDraft, true)
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
  end),
  case("the race: keeps its own draft when it is the oldest", function()
    local fake = github.new{ before = { [3] = function(self)
      self.releases[2] = opened_by("macos aarch64", {}, 200)
    end } }
    return publish(fake) or expect.equal(fake.releases[1].isDraft, false)
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)") or expect.equal(#fake.releases, 2)
  end),
  case("the race: decides only on a listing that shows its own draft", function()
    local fake = github.new{ before = { [2] = function(self) self.releases[1] = opened_by("macos aarch64") end },
                             listings = { [3] = {}, [4] = { opened_by("macos aarch64") } } }
    return publish(fake) or expect.equal(fake.pauses, 2) or expect.equal(#fake.releases, 1)
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
  end),
  case("the race: a release published meanwhile is the one it adds to", function()
    local fake = github.new{ before = { [3] = function(self) self.releases[2] = published({}, 200) end } }
    return publish(fake) or expect.equal(#fake.releases, 1)
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
  end),
  case("the race: two published releases of one tag are not green", function()
    local fake = github.new{ before = { [7] = function(self) self.releases[2] = published({}, 200) end } }
    return expect.contains(publish(fake), 'two published releases carry the tag "1.0.0"')
  end),
  case("the race: a release that went away is not green", function()
    local fake = github.new{ releases = { published() }, before = { [3] = function(self) self.releases = {} end } }
    return expect.contains(publish(fake), 'release "1.0.0" is gone after the upload')
  end),

  case("the guard: stops before it replaces another host's file", function()
    local fake = github.new{ releases = { published{ asset("a.jar", "macos aarch64") } } }
    local problem = publish(fake)
    return expect.contains(problem, '"a.jar" from linux x86_64 would replace the one macos aarch64 uploaded')
      or expect.contains(problem, "{os}") or expect.equal(#fake.calls, 1)
  end),
  case("the guard: names the host that uploaded between the look and the upload", function()
    local fake = github.new{ releases = { published() }, listings = { [3] = { published() } },
                             before = { [2] = function(self)
      self.releases[1].assets = { asset("a.jar", "windows x86_64") }
    end } }
    return expect.contains(publish(fake), "would replace the one windows x86_64 uploaded")
      or expect.equal(labels(fake.releases[1]), "a.jar (windows x86_64)") or expect.equal(fake.pauses, 1)
  end),
  case("the guard: names the host whose upload of that name GitHub is still taking", function()
    local fake = github.new{ releases = { published() }, before = { [2] = function(self)
      self.releases[1].assets = { asset("a.jar", "windows x86_64") }
    end }, answers = { [2] = github.answer(1, "", "gh: Not Found (HTTP 404)") } }
    return expect.contains(publish(fake), "would replace the one windows x86_64 uploaded")
  end),
  case("the guard: does not look for a host behind any other refusal", function()
    local fake = github.new{ releases = { published() },
                             answers = { [2] = github.answer(1, "", "gh: Bad credentials (HTTP 401)") } }
    return expect.contains(publish(fake), "Bad credentials") or expect.equal(#fake.calls, 2)
  end),
  case("the guard: a refusal nobody's file explains is reported as it is", function()
    local fake = github.new{ releases = { published() },
                             answers = { [2] = github.answer(1, "", "gh: Validation Failed (HTTP 422)") } }
    return expect.contains(publish(fake), 'could not upload "a.jar" on example/greeter. gh: Validation Failed')
  end),
  case("the guard: runs again after the upload", function()
    local fake = github.new{ releases = { published() }, before = { [3] = function(self)
      self.releases[1].assets = { asset("a.jar", "windows x86_64") }
    end } }
    return expect.contains(publish(fake), "would replace the one windows x86_64 uploaded")
  end),
  case("the guard: keeps a host's file from the files of all hosts", function()
    local fake = github.new{ releases = { held{ asset("a.jar", "macos aarch64") } } }
    return expect.contains(publish(fake, "close", nil, { file("a.jar", "all hosts") }),
                           '"a.jar" from all hosts would replace the one macos aarch64 uploaded')
      or expect.equal(fake.releases[1].isDraft, true)
  end),
  case("the guard: a label a person wrote is no host", function()
    local labelled = asset("a.jar", nil, "old")
    labelled.label = "a.jar (the good one)"
    return publish(github.new{ releases = { published{ labelled } } })
  end),

  case("digests: waits for the digest GitHub reports late", function()
    local fake = github.new{ releases = { published() }, disk = { ["out/a.jar"] = "" }, on_pause = function(self)
      if self.pauses == 2 then self.releases[1].assets[1].digest = "sha256:of out/a.jar" end
    end }
    return publish(fake) or expect.equal(fake.pauses, 2)
  end),
  case("digests: a difference fails naming the file, and the draft stays one", function()
    local fake = github.new{ disk = { ["out/b.jar"] = "other bytes" } }
    local problem = publish(fake, nil, { file("a.jar"), file("b.jar") })
    return expect.contains(problem, '"b.jar"') or expect.contains(problem, "sha256:other bytes")
      or expect.equal(fake.pauses, LOOKS - 1) or expect.equal(fake.releases[1].isDraft, true)
  end),

  case("open: creates a draft that names no host, for close to publish", function()
    local fake = github.new{}
    return publish(fake, "open") or expect.equal(fake.calls, { LOOK, create("") })
  end),
  case("open: keeps a draft that exists", function()
    local fake = github.new{ releases = { held{ asset("a.jar", "linux x86_64") } } }
    return publish(fake, "open") or expect.equal(fake.calls, { LOOK })
  end),
  case("open: refuses a published release", function()
    return expect.contains(publish(github.new{ releases = { published() } }, "open"), "is already published")
  end),
  case("open: creates nothing when it cannot look", function()
    local fake = github.new{ answers = { github.answer(1, "", "HTTP 502") } }
    return expect.contains(publish(fake, "open"), "HTTP 502") or expect.equal(#fake.calls, 1)
  end),

  case("upload: says to run open when there is no release", function()
    return expect.contains(publish(github.new{}, "upload"), 'run the step "open" first')
  end),
  case("upload: refuses a published release", function()
    return expect.contains(publish(github.new{ releases = { published() } }, "upload"), "is already published")
  end),
  case("upload: adds its files and leaves the draft and once alone", function()
    local fake = github.new{ releases = { held() } }
    return publish(fake, "upload", nil, { file("daukle.toml", "all hosts") })
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
      or expect.equal(fake.releases[1].isDraft, true) or expect.equal(fake.pauses, 0)
  end),

  case("close: uploads once and then publishes", function()
    local fake = github.new{ releases = { held() } }
    return publish(fake, "close", nil, { file("daukle.toml", "all hosts") }) or expect.equal(fake.calls, {
      LOOK, upload(1, "daukle.toml", "daukle.toml%20%28all%20hosts%29"), LOOK,
      on("PATCH", "1 -F draft=false --silent"), LOOK }) or expect.equal(fake.releases[1].isDraft, false)
  end),
  case("close: keeps a title a person gave the draft", function()
    local titled = held()
    titled.title = "The good release"
    local fake = github.new{ releases = { titled } }
    return publish(fake, "close") or expect.equal(fake.releases[1].isDraft, false)
      or expect.equal(fake.releases[1].title, "The good release")
  end),
  case("close: publishes a draft a host opened, without its name", function()
    local fake = github.new{ releases = { opened_by("macos aarch64") } }
    return publish(fake, "close") or expect.equal(fake.releases[1].title, "")
  end),
  case("close: a once that did not arrive leaves the draft", function()
    local fake = github.new{ releases = { held() }, disk = { ["out/daukle.toml"] = "other bytes" } }
    return expect.contains(publish(fake, "close", nil, { file("daukle.toml", "all hosts") }), '"daukle.toml"')
      or expect.equal(fake.releases[1].isDraft, true)
  end),
  case("close: says to run open when there is no release", function()
    return expect.contains(publish(github.new{}, "close"), 'run the step "open" first')
  end),

  case("a step it does not know names the three", function()
    return expect.contains(release.unknown_step("finish"),
                           'DAUKLE_RELEASE_STEP is "finish", and the steps are open, upload and close')
  end),
  case("the steps it knows, and none", function()
    return release.unknown_step(nil) or release.unknown_step("open") or release.unknown_step("upload")
      or release.unknown_step("close")
  end),
}
