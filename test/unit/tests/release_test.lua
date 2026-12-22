local release = daukle.require("lib/release")
local api = daukle.require("lib/api")
local github = daukle.require("tests/fake_github")
local expect = daukle.require("tests/expect")

local PATH = "repos/example/greeter/releases"
local LOOKS, SETTLING_LOOKS = release.LOOKS, release.SETTLING_LOOKS
local REFUSED = github.answer(1, "", "gh: Validation Failed (HTTP 422)")

local function file(name, owner)
  return { path = "out/" .. name, name = name, owner = owner or "linux x86_64", digest = "of out/" .. name }
end

local function asset(name, owner, digest, id)
  return { id = id or 7, name = name, label = owner and name .. " (" .. owner .. ")" or "",
           digest = "sha256:" .. (digest or "of out/" .. name) }
end

local function draft(title, held, id) return { id = id or 1, title = title, isDraft = true, assets = held or {} } end

local function published(held, id) return { id = id or 1, title = "", isDraft = false, assets = held or {} } end

local function opened(held, id) return draft("", held, id) end

local function opened_by(host, held, id) return draft("1.0.0 (" .. host .. ")", held, id) end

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

local function count(fake, kind)
  local number = 0
  for _, one in ipairs(fake.kinds) do if one == kind then number = number + 1 end end
  return number
end

local function called(fake, text) return expect.contains(table.concat(fake.calls, "\n"), text) end

local function case(name, check) return { name = name, check = check } end

return {
  case("alone: fills a draft and publishes it", function()
    local fake = github.new{}
    return publish(fake) or expect.equal(fake.kinds, {
      "list", "create", "list", "list", "list", "list", "list", "read", "upload", "read", "read", "list",
      "read published", "change", "read published", "list" })
      or expect.equal(fake.releases[1].isDraft, false) or expect.equal(fake.releases[1].title, "")
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
  end),
  case("alone: speaks to the API by release id", function()
    local fake = github.new{}
    return publish(fake)
      or expect.equal(fake.calls[1], 'api --paginate ' .. PATH .. '?per_page=100 --jq .[] | select(.tag_name =='
                                     .. ' "1.0.0") | ' .. api.FIELDS .. " | tojson")
      or expect.equal(fake.calls[2], "api --method POST " .. PATH .. " -f tag_name=1.0.0 -f name=1.0.0 (linux x86_64)"
                                     .. " -f body=a note -F draft=true --jq .id")
      or expect.equal(fake.calls[8], "api --method GET " .. PATH .. "/101 --jq " .. api.FIELDS .. " | tojson")
      or expect.equal(fake.calls[9], "api --method POST https://uploads.github.com/" .. PATH .. "/101/assets"
                                     .. "?name=a.jar&label=a.jar%20%28linux%20x86_64%29 --input out/a.jar"
                                     .. " --header Content-Type: application/octet-stream --silent")
      or expect.equal(fake.calls[14], "api --method PATCH " .. PATH .. "/101 --silent -f tag_name=1.0.0 -F draft=false -f name=")
      or expect.equal(fake.calls[15], "api --method GET " .. PATH .. "/tags/1.0.0 --jq " .. api.FIELDS .. " | tojson")
  end),
  case("alone: adds a file to a release, without waiting", function()
    local fake = github.new{ releases = { published{ asset("b.jar") } } }
    return publish(fake) or expect.equal(fake.kinds, {
      "list", "list", "read", "upload", "read", "read", "read published", "list" }) or expect.equal(fake.pauses, 0)
  end),
  case("alone: replaces its own file and one that says no host", function()
    local fake = github.new{ releases = { published{
      asset("a.jar", "linux x86_64", "old"), asset("b.jar", nil, "old", 8) } } }
    return publish(fake, nil, { file("a.jar"), file("b.jar") }) or called(fake, "/releases/assets/7 --silent")
      or called(fake, "/releases/assets/8 --silent")
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64),b.jar (linux x86_64)")
  end),
  case("alone: uploads once too, since no close follows", function()
    local fake = github.new{}
    return publish(fake, nil, nil, { file("daukle.toml", "all hosts") })
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64),daukle.toml (all hosts)")
  end),
  case("alone: publishes the draft another host's failed run left", function()
    local fake = github.new{ releases = { opened_by("macos aarch64") } }
    return publish(fake) or expect.equal(fake.releases[1].isDraft, false)
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
  end),
  case("alone: refuses a draft a person holds back, before it uploads", function()
    local fake = github.new{ releases = { draft("Not yet") } }
    return expect.contains(publish(fake), "is a draft someone holds back") or expect.equal(count(fake, "upload"), 0)
  end),
  case("alone: creates nothing when it cannot look", function()
    local fake = github.new{ answers = { ["list 1"] = github.answer(1, "", "gh: HTTP 502") } }
    return expect.equal(publish(fake), "could not list the releases on example/greeter. gh: HTTP 502")
      or expect.equal(#fake.calls, 1)
  end),
  case("alone: reports a failed create in gh's words", function()
    local fake = github.new{ answers = { ["create 1"] = github.answer(1, "", "gh: Repository is empty. (HTTP 422)") } }
    return expect.contains(publish(fake), "Repository is empty.") or expect.equal(#fake.calls, 2)
  end),
  case("alone: is not green when the release answering is another one", function()
    local fake = github.new{ releases = { published({}, 5) }, before = { ["read published 1"] = function(self)
      self.releases[2] = published({}, 2)
    end } }
    return expect.contains(publish(fake), "another published release answers")
  end),
  case("alone: is not green when the public release lacks the file", function()
    local fake = github.new{ releases = { published() }, before = { ["read published 1"] = function(self)
      self.releases[1].assets = {}
    end } }
    return expect.contains(publish(fake), 'does not hold "a.jar"')
  end),
  case("alone: quotes a tag inside the filter and escapes it in a path", function()
    local fake = github.new{ has_no_tag = true }
    release.publish{ gh = fake, repo = "example/greeter", tag = 'v/a"b', notes = "n", host = "linux x86_64",
                     step = "open", files = {}, once = {} }
    fake.has_no_tag = false
    release.publish{ gh = fake, repo = "example/greeter", tag = 'v/a"b', notes = "n", host = "linux x86_64",
                     step = "open", files = {}, once = {} }
    return called(fake, "/git/ref/tags/v/a%22b") or called(fake, '.tag_name == "v/a\\"b"')
  end),

  case("the race: leaves the oldest draft and removes its own", function()
    local fake = github.new{ before = { ["create 1"] = function(self) self.releases[1] = opened_by("macos aarch64") end } }
    return publish(fake) or expect.equal(#fake.releases, 1) or expect.equal(fake.releases[1].isDraft, false)
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
  end),
  case("the race: collects the older draft from any of its looks", function()
    local fake = github.new{ before = { ["create 1"] = function(self) self.releases[1] = opened_by("macos aarch64") end },
                             listings = { [2] = { opened_by("linux x86_64", {}, 101) },
                                          [4] = { opened_by("linux x86_64", {}, 101) },
                                          [5] = { opened_by("linux x86_64", {}, 101) },
                                          [6] = { opened_by("linux x86_64", {}, 101) } } }
    return publish(fake) or expect.equal(#fake.releases, 1) or expect.equal(fake.releases[1].id, 1)
  end),
  case("the race: looks until its own draft is listed", function()
    local empty = {}
    local fake = github.new{ listings = { empty, empty, empty, empty, empty, empty, empty } }
    return publish(fake) or expect.equal(count(fake, "list"), 8 + 2)
  end),
  case("the race: does not settle on a younger draft while its own is not listed", function()
    local younger = { opened_by("macos aarch64", {}, 200) }
    local fake = github.new{ listings = { [2] = younger, [3] = younger, [4] = younger, [5] = younger, [6] = younger,
                                          [7] = younger },
                             before = { ["create 1"] = function(self) self.releases[1] = younger[1] end } }
    return publish(fake) or expect.equal(#fake.releases, 2) or expect.equal(fake.releases[2].isDraft, false)
      or expect.equal(labels(fake.releases[2]), "a.jar (linux x86_64)")
  end),
  case("the race: does not remove its draft when it holds a file", function()
    local fake = github.new{ before = {
      ["create 1"] = function(self) self.releases[1] = opened_by("macos aarch64") end,
      ["change 1"] = function(self) self.releases[2].assets = { asset("w.zip", "windows x86_64") } end } }
    return expect.contains(publish(fake), 'is not the oldest and holds "w.zip"') or expect.equal(#fake.releases, 2)
      or expect.equal(count(fake, "remove"), 0) or expect.equal(count(fake, "upload"), 0)
  end),
  case("the race: gives its draft up before it looks at the files", function()
    local fake = github.new{ before = { ["create 1"] = function(self) self.releases[1] = opened_by("macos aarch64") end } }
    return publish(fake) or expect.equal(fake.calls[8], "api --method PATCH " .. PATH .. "/101 --silent -f tag_name=1.0.0 -f name=1.0.0 (given up by linux x86_64)")
      or expect.equal({ fake.kinds[9], fake.kinds[10] }, { "read", "remove" })
  end),
  case("the race: a host is not green on a draft given up during its upload", function()
    local fake = github.new{ releases = { opened_by("macos aarch64") }, before = { ["upload 1"] = function(self)
      self.releases[1].title = "1.0.0 (given up by linux x86_64)"
    end } }
    return expect.contains(publish(fake), "this host uploads to was removed") or expect.equal(fake.releases[1].isDraft, true)
  end),
  case("given up: one left over does not stand in the way, and an empty one of this host goes", function()
    local fake = github.new{ releases = { draft("1.0.0 (given up by linux x86_64)") } }
    return publish(fake) or expect.equal(#fake.releases, 1) or expect.equal(fake.releases[1].id, 101)
      or expect.equal(fake.releases[1].isDraft, false)
  end),
  case("given up: one another host left stays, and does not stand in the way", function()
    local fake = github.new{ releases = { draft("1.0.0 (given up by macos aarch64)") } }
    return publish(fake) or expect.equal(#fake.releases, 2) or expect.equal(fake.releases[2].isDraft, false)
      or expect.equal(count(fake, "remove"), 0)
  end),
  case("given up: one that holds a file stays", function()
    local fake = github.new{ releases = { draft("1.0.0 (given up by linux x86_64)", { asset("w.zip", "windows x86_64") }) } }
    return publish(fake) or expect.equal(#fake.releases, 2) or expect.equal(count(fake, "remove"), 0)
  end),
  case("given up: one that got a file since the listing stays", function()
    local left = draft("1.0.0 (given up by linux x86_64)")
    local fake = github.new{ releases = { left }, before = { ["read 1"] = function()
      left.assets = { asset("w.zip", "windows x86_64") }
    end } }
    return publish(fake) or expect.equal(count(fake, "remove"), 0)
  end),
  case("given up: removing it is no reason to fail", function()
    local fake = github.new{ releases = { draft("1.0.0 (given up by linux x86_64)") },
                             answers = { ["remove 1"] = github.answer(1, "", "gh: HTTP 502") } }
    return publish(fake)
  end),
  case("given up: open creates its draft beside one, and removes it", function()
    local fake = github.new{ releases = { draft("1.0.0 (given up by linux x86_64)") } }
    return publish(fake, "open") or expect.equal(#fake.releases, 1) or expect.equal(fake.releases[1].title, "")
  end),
  case("given up: upload removes nothing", function()
    local fake = github.new{ releases = { draft("1.0.0 (given up by linux x86_64)"), opened({}, 2) } }
    return publish(fake, "upload") or expect.equal(count(fake, "remove"), 0) or expect.equal(#fake.releases, 2)
  end),
  case("the race: does not publish when an older draft shows up", function()
    local fake = github.new{ before = { ["read 3"] = function(self)
      table.insert(self.releases, 1, opened_by("macos aarch64"))
    end } }
    return expect.contains(publish(fake), "comes before the one this host uploaded to") or expect.equal(count(fake, "change"), 0)
  end),
  case("the race: does not publish beside a release the listing does not show", function()
    local fake = github.new{ before = { ["read published 1"] = function(self) self.releases[2] = published({}, 200) end } }
    return expect.contains(publish(fake), "comes before the one this host uploaded to") or expect.equal(count(fake, "change"), 0)
  end),
  case("the race: a release published meanwhile is the one it adds to", function()
    local fake = github.new{ before = { ["list 2"] = function(self) self.releases[2] = published({}, 200) end } }
    return publish(fake) or expect.equal(#fake.releases, 1) or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
  end),
  case("the race: two published releases stop every host before it uploads", function()
    local fake = github.new{ releases = { published({}, 1), published({}, 2) } }
    return expect.contains(publish(fake), 'two published releases carry the tag "1.0.0"')
      or expect.equal(count(fake, "upload"), 0)
  end),
  case("the race: a second published release at the end is not green", function()
    local fake = github.new{ before = { ["list 8"] = function(self) self.releases[2] = published({}, 200) end } }
    return expect.contains(publish(fake), 'two published releases carry the tag "1.0.0"')
  end),
  case("the race: a release listed twice is one release", function()
    local one = published()
    local fake = github.new{ releases = { one }, listings = { { one, one }, { one, one }, { one, one } } }
    return publish(fake)
  end),

  case("the guard: stops before it replaces another host's file", function()
    local fake = github.new{ releases = { published{ asset("a.jar", "macos aarch64") } } }
    local problem = publish(fake)
    return expect.contains(problem, '"a.jar" from linux x86_64 would replace the one macos aarch64 uploaded')
      or expect.contains(problem, "{os}") or expect.equal(count(fake, "upload"), 0)
  end),
  case("the guard: names the host that uploaded between the look and the upload", function()
    local fake = github.new{ releases = { published() }, before = { ["upload 1"] = function(self)
      self.releases[1].assets = { asset("a.jar", "windows x86_64") }
    end } }
    return expect.contains(publish(fake), "would replace the one windows x86_64 uploaded")
      or expect.equal(labels(fake.releases[1]), "a.jar (windows x86_64)")
  end),
  case("the guard: names the host whose upload of that name GitHub is still taking", function()
    local fake = github.new{ releases = { published() }, before = { ["upload 1"] = function(self)
      self.releases[1].assets = { asset("a.jar", "windows x86_64") }
    end }, answers = { ["upload 1"] = github.answer(1, "", "gh: Not Found (HTTP 404)") } }
    return expect.contains(publish(fake), "would replace the one windows x86_64 uploaded")
  end),
  case("the guard: does not look for a host behind any other refusal", function()
    local fake = github.new{ releases = { published() },
                             answers = { ["upload 1"] = github.answer(1, "", "gh: Bad credentials (HTTP 401)") } }
    return expect.contains(publish(fake), "Bad credentials") or expect.equal(fake.pauses, 0)
  end),
  case("the guard: a refusal nobody's file explains is reported as it is", function()
    local fake = github.new{ releases = { published() }, answers = { ["upload 1"] = REFUSED } }
    return expect.contains(publish(fake), 'could not upload "a.jar" on example/greeter. gh: Validation Failed')
  end),
  case("the guard: runs again after the upload", function()
    local fake = github.new{ releases = { published() }, before = { ["read 2"] = function(self)
      self.releases[1].assets = { asset("a.jar", "windows x86_64") }
    end } }
    return expect.contains(publish(fake), "would replace the one windows x86_64 uploaded")
  end),
  case("the guard: keeps a host's file from the files of all hosts", function()
    local fake = github.new{ releases = { opened{ asset("a.jar", "macos aarch64") } } }
    return expect.contains(publish(fake, "close", nil, { file("a.jar", "all hosts") }),
                           '"a.jar" from all hosts would replace the one macos aarch64 uploaded')
      or expect.equal(fake.releases[1].isDraft, true)
  end),
  case("the guard: a label a person wrote is no host", function()
    local labelled = asset("a.jar", nil, "old")
    labelled.label = "a.jar (the good one)"
    return publish(github.new{ releases = { published{ labelled } } })
  end),
  case("the guard: finds its own file under the name GitHub gave it", function()
    local renamed = asset("b c.jar", "linux x86_64", "old")
    renamed.name = "b.c.jar"
    local fake = github.new{ releases = { published{ renamed } } }
    return publish(fake, nil, { file("b c.jar") }) or expect.equal(count(fake, "remove asset"), 1)
  end),
  case("the guard: a name GitHub gave another file is taken", function()
    local renamed = asset("b c.jar", "macos aarch64")
    renamed.name = "b.c.jar"
    local fake = github.new{ releases = { published{ renamed } } }
    return expect.contains(publish(fake, nil, { file("b.c.jar") }), 'GitHub stores "b c.jar" from macos aarch64 as "b.c.jar"')
      or expect.equal(count(fake, "remove asset"), 0)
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
      or expect.equal(fake.pauses, SETTLING_LOOKS - 1 + LOOKS - 1) or expect.equal(fake.releases[1].isDraft, true)
  end),

  case("open: creates a draft that names no host, for close to publish", function()
    local fake = github.new{}
    return publish(fake, "open") or expect.equal(count(fake, "list"), SETTLING_LOOKS)
      or expect.equal(fake.releases[1].title, "") or expect.equal(fake.releases[1].isDraft, true)
  end),
  case("open: keeps an empty draft as it is", function()
    local fake = github.new{ releases = { opened() } }
    return publish(fake, "open") or expect.equal(fake.kinds, { "read tag", "list", "read" })
  end),
  case("open: refuses a tag that does not exist", function()
    local fake = github.new{ has_no_tag = true }
    return expect.contains(publish(fake, "open"), 'there is no tag "1.0.0" on example/greeter')
      or expect.equal(#fake.calls, 1)
  end),
  case("open: refuses a published release", function()
    return expect.contains(publish(github.new{ releases = { published() } }, "open"), "is already published")
  end),
  case("open: creates nothing when it cannot look", function()
    local fake = github.new{ answers = { ["read tag 1"] = github.answer(1, "", "HTTP 502") } }
    return expect.contains(publish(fake, "open"), "HTTP 502") or expect.equal(#fake.calls, 1)
  end),

  case("upload: says to run open when a few looks show no release", function()
    local fake = github.new{}
    return expect.contains(publish(fake, "upload"), 'run the step "open" first')
      or expect.equal(count(fake, "list"), SETTLING_LOOKS)
  end),
  case("upload: waits for the draft open has just created", function()
    return publish(github.new{ releases = { opened() }, listings = { {}, {} } }, "upload")
  end),
  case("upload: refuses a published release", function()
    return expect.contains(publish(github.new{ releases = { published() } }, "upload"), "is already published")
  end),
  case("upload: adds its files and leaves the draft and once alone", function()
    local fake = github.new{ releases = { opened() } }
    return publish(fake, "upload", nil, { file("daukle.toml", "all hosts") })
      or expect.equal(labels(fake.releases[1]), "a.jar (linux x86_64)")
      or expect.equal(fake.releases[1].isDraft, true) or expect.equal(fake.pauses, 0)
  end),

  case("close: uploads once and then publishes", function()
    local fake = github.new{ releases = { opened() } }
    return publish(fake, "close", nil, { file("daukle.toml", "all hosts") })
      or expect.equal(labels(fake.releases[1]), "daukle.toml (all hosts)") or expect.equal(fake.releases[1].isDraft, false)
      or called(fake, "api --method PATCH " .. PATH .. "/1 --silent -f tag_name=1.0.0 -F draft=false")
  end),
  case("close: keeps a title a person gave the draft", function()
    local fake = github.new{ releases = { draft("The good release") } }
    return publish(fake, "close") or expect.equal(fake.releases[1].title, "The good release")
  end),
  case("close: publishes a draft a host opened, without its name", function()
    local fake = github.new{ releases = { opened_by("macos aarch64") } }
    return publish(fake, "close") or expect.equal(fake.releases[1].title, "")
  end),
  case("close: a once that did not arrive leaves the draft", function()
    local fake = github.new{ releases = { opened() }, disk = { ["out/daukle.toml"] = "other bytes" } }
    return expect.contains(publish(fake, "close", nil, { file("daukle.toml", "all hosts") }), '"daukle.toml"')
      or expect.equal(fake.releases[1].isDraft, true)
  end),
  case("close: says to run open when there is no release", function()
    return expect.contains(publish(github.new{}, "close"), 'run the step "open" first')
  end),
  case("close: refuses what an earlier run left, naming it", function()
    local fake = github.new{ releases = { opened{ asset("old.jar", "linux x86_64"), asset("a.jar", "linux x86_64", "old", 8) } } }
    return publish(fake, "open") or publish(fake, "upload")
      or expect.contains(publish(fake, "close"), 'holds files no host uploaded in this run: "old.jar". Delete them')
      or expect.equal(fake.releases[1].isDraft, true)
  end),
  case("close: publishes what every host replaced, and the notes without the mark", function()
    local fake = github.new{ releases = { opened{ asset("a.jar", "linux x86_64", "old") } } }
    fake.releases[1].notes = "a person's note"
    local problem = publish(fake, "open")
    if problem ~= nil then return problem end
    return expect.contains(fake.releases[1].notes, "daukle: files of an earlier run: 7")
      or publish(fake, "open") or publish(fake, "upload") or publish(fake, "close")
      or expect.equal(fake.releases[1].notes, "a person's note") or expect.equal(fake.releases[1].isDraft, false)
  end),
  case("close: refuses a file a person put there", function()
    local fake = github.new{ releases = { opened{ asset("notes.txt") } } }
    return expect.contains(publish(fake, "close"), '"notes.txt"') or expect.equal(fake.releases[1].isDraft, true)
  end),
  case("close: can be repeated once its release is public", function()
    local fake = github.new{ releases = { opened() } }
    local once = { file("daukle.toml", "all hosts") }
    return publish(fake, "close", nil, once) or publish(fake, "close", nil, once) or expect.equal(count(fake, "change"), 1)
  end),
  case("close: a refused publish that landed is a publish", function()
    local fake = github.new{ releases = { opened() }, answers = { ["change 1"] = REFUSED },
                             before = { ["change 1"] = function(self) self.releases[1].isDraft = false end } }
    return publish(fake, "close")
  end),
  case("close: a refused publish that did not land is reported in gh's words", function()
    local fake = github.new{ releases = { opened() }, answers = { ["change 1"] = REFUSED } }
    return expect.contains(publish(fake, "close"), "could not publish release \"1.0.0\" on example/greeter. gh: Validation Failed")
      or expect.equal(fake.pauses, SETTLING_LOOKS - 1)
  end),
  case("close: is green on a public release that holds the same once", function()
    local fake = github.new{ releases = { published{ asset("daukle.toml", "all hosts") } } }
    return publish(fake, "close", nil, { file("daukle.toml", "all hosts") }) or expect.equal(count(fake, "upload"), 0)
  end),
  case("close: refuses a public release with another once", function()
    local fake = github.new{ releases = { published{ asset("daukle.toml", "all hosts", "old") } } }
    return expect.contains(publish(fake, "close", nil, { file("daukle.toml", "all hosts") }), "is already published")
      or expect.equal(count(fake, "upload"), 0)
  end),

  case("a step it does not know names the four", function()
    return expect.contains(release.unknown_step("finish"),
                           'DAUKLE_RELEASE_STEP is "finish", and the steps are check, open, upload and close')
  end),
  case("the steps it knows, and none", function()
    return release.unknown_step(nil) or release.unknown_step("open") or release.unknown_step("upload")
      or release.unknown_step("close") or release.unknown_step("check")
  end),
}
