local function option(argv, name)
  for index = 1, #argv do
    if argv[index] == name then return argv[index + 1] end
  end
end

local function field(argv, name)
  for index = 1, #argv do
    if argv[index]:sub(1, #name + 1) == name .. "=" then return argv[index]:sub(#name + 2) end
  end
end

local function answer(code, stdout, stderr) return { code = code, stdout = stdout or "", stderr = stderr or "" } end

local function decoded(text)
  return (text:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

local function find(list, key, wanted)
  for index, one in ipairs(list) do
    if one[key] == wanted then return index, one end
  end
end

-- daukle.json_parse answers every number as a float, which reads "7.0" in a path.
local function copy(release)
  local assets = {}
  for index, asset in ipairs(release.assets) do
    assets[index] = { id = asset.id + 0.0, name = asset.name, label = asset.label, digest = asset.digest }
  end
  return { id = release.id + 0.0, title = release.title, isDraft = release.isDraft, assets = assets }
end

local function copy_all(releases)
  local copies = {}
  for index, release in ipairs(releases) do copies[index] = copy(release) end
  return copies
end

--- GitHub as the measurements on daukle/sandbox found it, holding the releases of one tag. A hook
--- runs before the call of its number, which is how a second host acts between two calls of this one.
local function new(options)
  local fake = { releases = options.releases or {}, disk = options.disk or {}, calls = {}, pauses = 0,
                 before = options.before or {}, answers = options.answers or {}, listings = options.listings or {},
                 on_pause = options.on_pause, next_id = 100 }

  local function new_id()
    fake.next_id = fake.next_id + 1
    return fake.next_id
  end

  local function list()
    local listed = copy_all(fake.listings[#fake.calls] or fake.releases)
    fake.by_line = {}
    local lines = {}
    for index, release in ipairs(listed) do
      lines[index] = "release " .. index
      fake.by_line[lines[index]] = release
    end
    return answer(0, table.concat(lines, "\n"))
  end

  local function create(argv)
    local id = new_id()
    fake.releases[#fake.releases + 1] = { id = id, title = field(argv, "name"), assets = {},
                                          isDraft = field(argv, "draft") == "true" }
    return answer(0, id .. "\n")
  end

  local function upload(argv)
    local id, name, label = argv[4]:match("/releases/(%d+)/assets%?name=([^&]*)&label=(.*)$")
    local _, release = find(fake.releases, "id", tonumber(id))
    if release == nil then return answer(1, "", "gh: Not Found (HTTP 404)") end
    if find(release.assets, "name", decoded(name)) ~= nil then
      return answer(1, "", "gh: Validation Failed (HTTP 422)")
    end
    local path = option(argv, "--input")
    release.assets[#release.assets + 1] = { id = new_id(), name = decoded(name), label = decoded(label),
                                            digest = "sha256:" .. (fake.disk[path] or "of " .. path) }
    return answer(0)
  end

  local function remove_asset(id)
    for _, release in ipairs(fake.releases) do
      local index = find(release.assets, "id", id)
      if index ~= nil then table.remove(release.assets, index) return answer(0) end
    end
    return answer(1, "", "gh: Not Found (HTTP 404)")
  end

  local function change(argv)
    local index, release = find(fake.releases, "id", tonumber(argv[4]:match("(%d+)$")))
    if index == nil then return answer(1, "", "gh: Not Found (HTTP 404)") end
    if argv[3] == "DELETE" then table.remove(fake.releases, index) return answer(0) end
    release.isDraft = false
    release.title = field(argv, "name") or release.title
    return answer(0)
  end

  local function respond(argv)
    if argv[2] == "--paginate" then return list() end
    if argv[4]:find("^https://uploads") then return upload(argv) end
    if argv[3] == "POST" then return create(argv) end
    if argv[4]:find("/assets/", 1, true) then return remove_asset(tonumber(argv[4]:match("(%d+)$"))) end
    return change(argv)
  end

  function fake.run(argv)
    fake.calls[#fake.calls + 1] = table.concat(argv, " ")
    local number = #fake.calls
    if fake.before[number] ~= nil then fake.before[number](fake) end
    return fake.answers[number] or respond(argv)
  end

  function fake.parse(line) return fake.by_line[line] end

  function fake.pause()
    fake.pauses = fake.pauses + 1
    if fake.on_pause ~= nil then fake.on_pause(fake) end
  end

  return fake
end

return { new = new, answer = answer }
