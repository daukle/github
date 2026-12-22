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
  return { id = release.id + 0.0, title = release.title, notes = release.notes or "", isDraft = release.isDraft,
           assets = assets }
end

local function kind_of(argv)
  local path = argv[4]
  if argv[2] == "--paginate" then return "list" end
  if path:find("^https://uploads") then return "upload" end
  if path:find("/assets/", 1, true) then return "remove asset" end
  if path:find("/git/ref/tags/", 1, true) then return "read tag" end
  if path:find("/releases/tags/", 1, true) then return "read published" end
  return ({ GET = "read", POST = "create", PATCH = "change", DELETE = "remove" })[argv[3]]
end

--- GitHub as the measurements on daukle/sandbox found it, holding the releases of one tag. `before`
--- and `answers` are keyed by a kind of call and its number, as in "upload 1": a hook is how a second
--- host acts between two calls of this one. `listings` answers a list by its number.
local function new(options)
  local fake = { releases = options.releases or {}, disk = options.disk or {}, calls = {}, kinds = {}, pauses = 0,
                 before = options.before or {}, answers = options.answers or {}, listings = options.listings or {},
                 on_pause = options.on_pause, has_no_tag = options.has_no_tag, next_id = 100 }
  local counts, parsed, lines = {}, {}, 0

  local function new_id()
    fake.next_id = fake.next_id + 1
    return fake.next_id
  end

  local function line_of(release)
    lines = lines + 1
    parsed["line " .. lines] = copy(release)
    return "line " .. lines .. "\n"
  end

  local function not_found() return answer(1, "", "gh: Not Found (HTTP 404)") end

  local function release_in(argv) return find(fake.releases, "id", tonumber(argv[4]:match("(%d+)$"))) end

  local respond = {}

  respond["list"] = function()
    local text = {}
    for _, release in ipairs(fake.listings[counts["list"]] or fake.releases) do
      if not release.has_lost_its_tag then text[#text + 1] = line_of(release) end
    end
    return answer(0, table.concat(text))
  end

  respond["read"] = function(argv)
    local _, release = release_in(argv)
    return release ~= nil and answer(0, line_of(release)) or not_found()
  end

  respond["read published"] = function()
    local answering
    for _, release in ipairs(fake.releases) do
      if not release.isDraft and (answering == nil or release.id < answering.id) then answering = release end
    end
    return answering ~= nil and answer(0, line_of(answering)) or not_found()
  end

  respond["read tag"] = function() return fake.has_no_tag and not_found() or answer(0) end

  respond["create"] = function(argv)
    local id = new_id()
    fake.releases[#fake.releases + 1] = { id = id, title = field(argv, "name"), notes = field(argv, "body"),
                                          assets = {}, isDraft = field(argv, "draft") == "true" }
    return answer(0, id .. "\n")
  end

  respond["upload"] = function(argv)
    local id, name, label = argv[4]:match("/releases/(%d+)/assets%?name=([^&]*)&label=(.*)$")
    local _, release = find(fake.releases, "id", tonumber(id))
    if release == nil then return not_found() end
    if find(release.assets, "name", decoded(name)) ~= nil then
      return answer(1, "", "gh: Validation Failed (HTTP 422)")
    end
    local path = option(argv, "--input")
    release.assets[#release.assets + 1] = { id = new_id(), name = decoded(name), label = decoded(label),
                                            digest = "sha256:" .. (fake.disk[path] or "of " .. path) }
    return answer(0)
  end

  respond["remove asset"] = function(argv)
    for _, release in ipairs(fake.releases) do
      local index = find(release.assets, "id", tonumber(argv[4]:match("(%d+)$")))
      if index ~= nil then table.remove(release.assets, index) return answer(0) end
    end
    return not_found()
  end

  respond["remove"] = function(argv)
    local index = release_in(argv)
    if index == nil then return not_found() end
    table.remove(fake.releases, index)
    return answer(0)
  end

  respond["change"] = function(argv)
    local _, release = release_in(argv)
    if release == nil then return not_found() end
    if field(argv, "draft") == "false" then release.isDraft = false end
    release.has_lost_its_tag = release.isDraft and field(argv, "tag_name") == nil
    release.title = field(argv, "name") or release.title
    release.notes = field(argv, "body") or release.notes
    return answer(0)
  end

  function fake.run(argv)
    local kind = kind_of(argv)
    counts[kind] = (counts[kind] or 0) + 1
    fake.calls[#fake.calls + 1] = table.concat(argv, " ")
    fake.kinds[#fake.kinds + 1] = kind
    local key = kind .. " " .. counts[kind]
    if fake.before[key] ~= nil then fake.before[key](fake) end
    return fake.answers[key] or respond[kind](argv)
  end

  function fake.parse(line) return parsed[line] end

  function fake.pause()
    fake.pauses = fake.pauses + 1
    if fake.on_pause ~= nil then fake.on_pause(fake) end
  end

  return fake
end

return { new = new, answer = answer }
