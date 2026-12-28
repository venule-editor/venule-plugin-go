-- What the commands of venule-go do. Each function in `go` belongs to an entry in plugin.toml.
local go = {}

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function count(n, one) return n .. " " .. one .. (n == 1 and "" or "s") end
local function add(list, x) list[#list + 1] = x end
local function lines(s) return ((s or ""):gsub("\r\n", "\n") .. "\n"):gmatch("(.-)\n") end
-- The folder of a path with a slash at the end, or nothing for the project's own.
local function dir_of(path) return path:match("^(.*/)[^/]*$") or "" end
-- How Go wants to hear about a folder.
local function package_dir(path) return "./" .. dir_of(path):gsub("/$", "") end

-- Checking ---------------------------------------------------------------------

-- The number of the check that goes on.
local going

-- Problems by their place, each of them once.
local function new_report() return { problems = {}, seen = {}, other = {}, errors = 0, warnings = 0 } end

local function report(out, path, row, col, message, level)
  path = path:gsub("^%./", "")
  -- vet repeats the first thing the compiler says.
  local key = path .. ":" .. row .. ":" .. col .. ":" .. message
  if out.seen[key] then return end
  out.seen[key] = true
  add(out.problems, { path = path, row = tonumber(row), col = math.max(tonumber(col), 1), message = message, level = level })
  if level == "error" then out.errors = out.errors + 1 else out.warnings = out.warnings + 1 end
end

-- Reads `path:row:col: message`, which vet and the compiler print. Lines with a tab go on with the
-- message above them.
local function read_lines(out, text, level)
  local broken = false
  for line in lines(text) do
    local vet = line:match("^vet: (.*)")
    local path, row, col, message = (vet or line):match("^%s*(.-%.go):(%d+):(%d+): (.*)")
    if path then
      broken = broken or vet ~= nil
      report(out, path, row, col, message, vet and "error" or level)
    elseif line:match("^\t") and #out.problems > 0 then
      local p = out.problems[#out.problems]
      p.message = p.message .. "\n" .. trim(line)
    elseif line:match("%S") and not line:match("^# ") then
      add(out.other, line)
    end
  end
  return broken
end

local function show(out, result, here)
  local list = {}
  table.sort(out.problems, function(a, b)
    if a.path ~= b.path then return a.path < b.path end
    if a.row ~= b.row then return a.row < b.row end
    return a.col < b.col
  end)
  local mine = false
  for _, p in ipairs(out.problems) do
    add(list, p.path .. ":" .. p.row .. ":" .. p.col .. ": " .. p.message:gsub("\n", "\n    "))
    if p.path == here then mine = true end
  end
  local text = {}
  for _, entry in ipairs(list) do for l in lines(entry) do add(text, l) end end
  if #list > 0 and #out.other > 0 then add(text, "") end
  for _, l in ipairs(out.other) do add(text, l) end
  ven.problems("check", out.problems)

  if #out.problems == 0 then
    if result.code == 0 then
      ven.panel("Check", { "No problems" }, "keep")
      return ven.say("No problems", "good")
    end
    -- It did not get as far as the code: a mistake in go.mod, no network, a wrong setting.
    ven.panel("Check", #text > 0 and text or { "It ended without a word" })
    return ven.say("The check did not work", "bad")
  end
  local what = {}
  if out.errors > 0 then add(what, count(out.errors, "error")) end
  if out.warnings > 0 then add(what, count(out.warnings, "warning")) end
  ven.panel("Check", text, "keep")
  ven.say(table.concat(what, " and ") .. ". " .. (mine and "]d goes there" or "Space d lists them") .. ", Space o shows more", out.errors > 0 and "bad" or nil)
end

-- Runs a program for the check that goes on. An older check that still runs has nothing to say.
local function step(command, done)
  local mine
  command.beside = true
  mine = ven.run(command, function(result)
    if going ~= mine then return end
    going = nil
    if result.code == -1 then return ven.say(trim(result.err):match("^[^\n]+") or "The check was stopped", "bad") end
    done(result)
  end)
  going = mine
end

local function vet(file)
  step({ "go", "vet", "./..." }, function(result)
    local out = new_report()
    if not read_lines(out, result.err, "warning") then return show(out, result, file.path) end
    -- In code that does not compile vet stops at the first mistake. The compiler has them all.
    step({ "go", "build", "-gcflags=-e", "-o", "/dev/null", "./..." }, function(built)
      out.other = {}
      read_lines(out, built.err, "error")
      show(out, result, file.path)
    end)
  end)
end

local function golangci(file)
  step({ "golangci-lint", "run", "--output.json.path", "stdout", "--show-stats=false", "./..." }, function(result)
    local out, found = new_report(), nil
    for line in lines(result.out) do
      if not found and line:match('^{"Issues":') then found = ven.json(line) end
    end
    if not found and result.err:find("unknown flag", 1, true) then
      return ven.say("This needs golangci-lint 2. Yours is older", "bad")
    end
    for _, issue in ipairs(found and found.Issues or {}) do
      local pos, broken = issue.Pos or {}, issue.FromLinter == "typecheck"
      if broken and issue.Text:find("\n", 1, true) then
        -- What the compiler said about a whole package, with places of its own.
        local more = new_report()
        read_lines(more, issue.Text:gsub("^: ", ""), "error")
        for _, p in ipairs(more.problems) do report(out, p.path, p.row, p.col, p.message, p.level) end
      elseif pos.Filename and (pos.Line or 0) > 0 then
        local error = broken or issue.Severity == "error"
        report(out, pos.Filename, pos.Line, pos.Column or 1, issue.Text .. (broken and "" or " (" .. issue.FromLinter .. ")"), error and "error" or "warning")
      else
        add(out.other, issue.Text)
      end
    end
    if #out.problems == 0 then for l in lines(trim(result.err)) do if l ~= "" then add(out.other, l) end end end
    show(out, result, file.path)
  end)
end

function go.check(file)
  local tool = ven.setting("check")
  if tool == "auto" then
    tool = "vet"
    for _, ending in ipairs({ "yml", "yaml", "toml", "json" }) do if ven.exists(".golangci." .. ending) then tool = "golangci-lint" end end
  end
  if tool ~= "vet" and tool ~= "golangci-lint" then return ven.say("The setting `check` can be auto, vet or golangci-lint", "bad") end
  if going then ven.stop(going) end
  ven.say("Checking…")
  if tool == "vet" then vet(file) else golangci(file) end
end

-- Commands ---------------------------------------------------------------------

-- Splits what you type like a shell does: at spaces, except in quotes.
local function words(s)
  local out, at = {}, 1
  while true do
    at = s:find("%S", at)
    if not at then return out end
    local word = ""
    while at <= #s and not s:sub(at, at):match("%s") do
      local c = s:sub(at, at)
      local stop = (c == "'" or c == '"') and s:find(c, at + 1, true)
      if stop then
        word, at = word .. s:sub(at + 1, stop - 1), stop + 1
      else
        word, at = word .. c, at + 1
      end
    end
    add(out, word)
  end
end

function go.command(file)
  local here = package_dir(file.path)
  local items = {
    { title = "get", note = "add a dependency or change its version" },
    { title = "mod tidy", note = "add what is missing in go.mod, remove what is not used" },
    { title = "run " .. here, note = "build a program and run it" },
    { title = "build ./...", note = "build everything" },
    { title = "generate ./...", note = "run the //go:generate lines" },
    { title = "fix ./...", note = "use newer ways to write things" },
    { title = "test -race ./...", note = "tests, looking for data races" },
    { title = "test -cover ./...", note = "tests, and how much of the code they reach" },
    { title = "test -run ^$ -bench . " .. here, note = "benchmarks of this package" },
    { title = "get -u ./...", note = "newer versions of all dependencies" },
    { title = "list -m -u all", note = "which dependencies have newer versions" },
    { title = "mod why -m", note = "what needs a module" },
    { title = "work sync", note = "bring the modules of a workspace in step" },
    { title = "install", note = "build a program into ~/go/bin" },
    { title = "env", note = "Go's settings" },
  }
  ven.pick("Go", items, function(item)
    ven.ask("go", function(line)
      local command = { "go", output = "show" }
      for _, w in ipairs(words(line)) do add(command, w) end
      if #command == 1 then return end
      ven.run(command, function(done)
        local good = done.code == 0
        ven.say("go " .. trim(line) .. (good and " is done" or " failed"), good and "good" or "bad")
      end)
    end, item.title .. " ")
  end)
end

-- New files --------------------------------------------------------------------

local keywords = {}
for w in ([[break case chan const continue default defer else fallthrough for func go goto if import interface map
  package range return select struct switch type var]]):gmatch("%a+") do keywords[w] = true end

local function package_in(text)
  for line in lines(text) do
    local name = line:match("^package%s+([%w_\128-\255]+)")
    if name then return name end
  end
end

-- The name of a folder as the name of a package, or nothing if none can be made of it.
local function package_named(path)
  local parts = {}
  for part in path:gmatch("[^/]+") do add(parts, part) end
  -- example.com/shop/v2 is the package shop.
  if #parts > 1 and parts[#parts]:match("^v%d+$") then parts[#parts] = nil end
  local name = (parts[#parts] or ""):gsub("^go%-", ""):gsub("%.go$", ""):gsub("[^%w_]", ""):lower()
  if name ~= "" and not name:match("^%d") and not keywords[name] then return name end
end

-- The package that a file belongs to. The files beside it know best.
local function package_of(path)
  local dir = dir_of(path)
  local spare
  for _, other in ipairs(ven.find(dir .. "*.go")) do
    if other ~= path then
      local text = ven.read(other) or ""
      local name = package_in(text)
      -- A file that is never built with the others can have any package.
      if name and not text:match("^//go:build ignore") and not text:match("\n//go:build ignore") then
        if not other:match("_test%.go$") then return name end
        spare = spare or name:gsub("_test$", "")
      end
    end
  end
  if spare then return spare end
  if dir == "" then
    if path == "main.go" then return "main" end
    return package_named((ven.read("go.mod") or ""):match("module%s+\"?([^%s\"]+)") or "") or "main"
  end
  if dir:match("^cmd/[^/]+/$") or dir:match("/cmd/[^/]+/$") then return "main" end
  return package_named(dir) or "main"
end

-- The text of a new file, and where to start writing.
local function skeleton(path)
  local name = package_of(path)
  if path:match("_test%.go$") then
    return { "package " .. name, "", 'import "testing"', "", "func Test(t *testing.T) {", "\t", "}" }, 5, 10
  end
  if name == "main" and #ven.find(dir_of(path) .. "*.go") == 0 then
    return { "package main", "", "func main() {", "\t", "}" }, 4, 2
  end
  return { "package " .. name, "", "" }, 3, 1
end

function go.created(file)
  if file:text():match("%S") or not file.path:match("%.go$") or not ven.setting("fill_new_files") then return end
  local new, row, col = skeleton(file.path)
  file:edit({ row = 1, end_row = file:rows(), lines = new })
  ven.open(file.path, row, col)
end

function go.new_file(file)
  ven.ask("New file, or a folder with / at the end for a package:", function(answer)
    local path = trim(answer):gsub("^%./", "")
    if path == "" or path == dir_of(file.path) then return end
    if path:match("^/") or path:match("%.%.") then return ven.say("“" .. answer .. "” is not in this module", "bad") end
    if path:match("/$") then
      local name = package_named(path)
      if not name then return ven.say("“" .. answer .. "” is no name for a package", "bad") end
      path = path .. (package_of(path .. "x.go") == "main" and "main" or name)
    end
    if not path:match("%.go$") then path = path .. ".go" end
    if ven.exists(path) then
      ven.open(path)
      return ven.say(path .. " is there already")
    end
    local new, row, col = skeleton(path)
    ven.create(path, table.concat(new, "\n") .. "\n")
    ven.open(path, row, col)
  end, dir_of(file.path))
end

-- Tests ------------------------------------------------------------------------

-- The function or method around a row, and the type it belongs to.
local function function_at(file, row)
  while (file:line(row) or ""):match("^//") do row = row + 1 end
  for r = row, 1, -1 do
    local line = file:line(r) or ""
    local on, method = line:match("^func%s*(%b())%s*([%w_\128-\255]+)")
    if on then return method, on:match("([%w_\128-\255]+)%s*%)$") or on:match("([%w_\128-\255]+)%s*%[[^%]]*%]%s*%)$") end
    local name = line:match("^func%s+([%w_\128-\255]+)")
    if name then return name end
    -- Below the end of a function the cursor is in none.
    if r < row and line:match("^}") then return end
  end
end

local function capital(s) return (s:gsub("^%l", string.upper)) end

-- The names that tests for a function tend to have, the best one first.
local function test_names(name, on)
  local out = {}
  if on then
    add(out, "Test" .. capital(on) .. "_" .. name)
    add(out, "Test" .. capital(on) .. "_" .. capital(name))
    add(out, "Test" .. capital(on) .. capital(name))
  end
  add(out, "Test" .. capital(name))
  add(out, "Test_" .. name)
  return out
end

-- The row and the name of the function in `text` for which `fits` says yes.
local function find_function(text, fits)
  local row = 0
  for line in lines(text) do
    row = row + 1
    local on, name = line:match("^func%s*(%b())%s*([%w_\128-\255]+)")
    if on then
      on = on:match("([%w_\128-\255]+)%s*%)$") or on:match("([%w_\128-\255]+)%s*%[[^%]]*%]%s*%)$")
    else
      name = line:match("^func%s+([%w_\128-\255]+)")
    end
    if name and fits(name, on) then return row end
  end
end

function go.code_and_tests(file)
  local base = file.path:match("^(.*)%.go$")
  if not base then return ven.say("Save this file first", "bad") end
  local name, on = function_at(file, file:cursor().row)
  local code = base:match("^(.*)_test$")
  if code then
    local path = code .. ".go"
    if not ven.exists(path) then
      -- cart_internal_test.go and the like.
      local shorter = code:match("^(.*)_[^_/]+$")
      if not shorter or not ven.exists(shorter .. ".go") then return ven.say("There is no " .. path, "bad") end
      path = shorter .. ".go"
    end
    local row = name and find_function(ven.read(path) or "", function(n, o)
      for _, t in ipairs(test_names(n, o)) do if t == name then return true end end
    end)
    return ven.open(path, row, row and 1)
  end

  local path = base .. "_test.go"
  local text = ven.read(path)
  if text then
    local row
    for _, t in ipairs(name and test_names(name, on) or {}) do
      row = row or find_function(text, function(n, o) return n == t and not o end)
    end
    return ven.open(path, row, row and 1)
  end
  local new = "Test"
  if name and name ~= "main" and name ~= "init" then new = test_names(name, on)[1] end
  -- Go takes no test called Testsum.
  ven.create(path, "package " .. (package_in(file:text()) or package_of(path)) .. '\n\nimport "testing"\n\nfunc ' .. new .. "(t *testing.T) {\n\t\n}\n")
  if new == "Test" then ven.open(path, 5, 10) else ven.open(path, 6, 2) end
  ven.say(path .. " is new")
end

-- Documentation ----------------------------------------------------------------

-- The packages a file imports, by the name it calls them.
local function imports(file)
  local out, open = {}, false
  for r = 1, file:rows() do
    local line = file:line(r)
    if line:match("^import%s*%(") then open = true
    elseif open and line:match("^%s*%)") then open = false
    elseif open or line:match("^import%s") then
      local alias, path = line:gsub("^import", ""):match('^%s*([%w_%.]*)%s*["`]([^"`]+)["`]')
      if path then
        local name = path:gsub("/v%d+$", ""):match("[^/]+$"):gsub("%.v%d+$", "")
        out[alias ~= "" and alias or name] = path
        if alias == "" then out[name:gsub("^go%-", ""):gsub("%-go$", "")] = path end
      end
    elseif line:match("^func%s") or line:match("^type%s") then
      break
    end
  end
  return out
end

-- What the cursor is on, such as `http.Client`.
local function name_at(file)
  local at = file:cursor()
  local line, from = file:line(at.row) or "", 1
  while true do
    local a, z = line:find("[%w_\128-\255][%w_%.\128-\255]*", from)
    if not a then return "" end
    if at.col >= a and at.col <= z then
      -- Not further than the word under the cursor.
      local stop = line:find(".", at.col, true)
      local name = line:sub(a, math.min(z, (stop or z + 1) - 1))
      return keywords[name] and "" or name
    end
    from = z + 1
  end
end

function go.doc(file)
  local known, dir = imports(file), package_dir(file.path)
  ven.ask("go doc", function(answer)
    local what = trim(answer)
    if what == "" then return end
    local first, rest = what:match("^([%w_]+)(.*)$")
    local tries = {}
    if first and known[first] and not rest:find("[/%s]") then
      add(tries, { "go", "doc", known[first] .. rest })
    else
      -- A name without a package is most likely from this one.
      if first and not rest:find("[/%s]") then add(tries, { "go", "doc", "-u", dir, what }) end
      local command = { "go", "doc" }
      for _, w in ipairs(words(what)) do add(command, w) end
      add(tries, command)
    end
    local function try(i)
      ven.run(tries[i], function(result)
        if result.code == 0 then return ven.panel(what, result.out) end
        if tries[i + 1] and result.code ~= -1 then return try(i + 1) end
        ven.say(result.code == -1 and trim(result.err):match("^[^\n]+") or "go doc knows nothing about " .. what, "bad")
      end)
    end
    try(1)
  end, name_at(file))
end

return go
