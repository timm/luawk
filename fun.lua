#!/usr/bin/env lua
-- fun: Lua, less noise. (c) 2026 Tim Menzies, MIT. lua fun.lua [-c] x.fun
-- fun is function, let is local, != is ~=, `for x of t` walks ipairs(t).
-- \a,b -> e is a lambda; `fun f(a) = e` is a one-line function.
-- Indents close blocks: a line starting if/elseif/else/for/while/fun/
-- let fun, with deeper lines under it, gets its `end` (and if, for,
-- while get then/do). One-liners and fun(..) inside lines spell out `end`.
-- Assumes: indent with spaces; headers fit on one line; no block
-- comments; no `--` or escaped quotes in strings.
local NEED = {["if"]="then", ["elseif"]="then", ["for"]="do", ["while"]="do"}
local OPEN = {["if"]=1, ["for"]=1, ["while"]=1, fun=1}

local function upto(s, i, d)         -- end of the expression at i: , ; ) ]
  for j = i, #s do                   -- } `end`, comment or newline, at depth 0
    local c = s:sub(j, j)
    if c:match"[%(%[{]" then d = d + 1
    elseif c:match"[%)%]}]" then if d == 0 then return j end; d = d - 1
    elseif d == 0 and (c:match"[,;\n\4]" or s:find("^%f[%w_]end%f[^%w_]", j))
    then return j end end
  return #s + 1 end

local function sugar(s, pat, f)      -- pat's head, then e ==> f(head)..e.." end"
  local i, h, b = s:match(pat)
  if not i then return s end
  local k = upto(s, b, 0)
  return sugar(s:sub(1, i-1)..f(h)..s:sub(b, k-1).." end"..s:sub(k), pat, f) end

local function blocks(s)             -- then/do, `of`, and the ends indents imply
  local code, tail, stack, last = {}, {}, {}
  for line in (s.."\n"):gmatch"(.-)\n" do
    local n, t = #code + 1, line:match"%s*\4%d+\2[%s\3]*$" or line:match"[%s\3]*$"
    code[n], tail[n] = line:sub(1, #line - #t), t end
  local function ind(j) return code[j] and code[j]:find"%S" end
  local function close(n, w)         -- pop blocks indented >= n; else, elseif
    while stack[1] and stack[#stack][1] >= n do  -- continue an if, no `end`
      local b = table.remove(stack)
      if not (b[1] == n and (w == "else" or w == "elseif")) then
        code[last] = code[last].." end" end end end
  for j = 1, #code do
    local n = ind(j)
    if n then
      local w = code[j]:match"^%s*let%s+(fun)%f[^%w_]" or code[j]:match"^%s*([%a_]+)"
      close(n, w)
      if w == "for" then code[j] = code[j]
        :gsub("^(%s*for%s+)([%w_]+)%s+of%s+(.-)(%s+do%f[^%w_].*)$", "%1_,%2 in ipairs(%3)%4")
        :gsub("^(%s*for%s+)([%w_]+)%s+of%s+(.*)$", "%1_,%2 in ipairs(%3)") end
      if NEED[w] and not code[j]:find("%f[%w_]"..NEED[w].."%f[^%w_]") then
        code[j] = code[j].." "..NEED[w] end
      local k = j + 1
      while code[k] and not ind(k) do k = k + 1 end
      if w == "else" or w == "elseif" or OPEN[w] and (ind(k) or 0) > n then
        stack[#stack+1] = {n, w} end
      last = j end end
  close(1)
  for j = 1, #code do code[j] = code[j]..tail[j] end
  return table.concat(code, "\n") end

local function fun(s)                -- hide strings (\1n\2), comments (\4n\2)
  local keep = {}
  local function hide(tag) return function(x) keep[#keep+1] = x
    return tag..#keep.."\2"..x:gsub("[^\n]", ""):gsub("\n", "\3\n") end end
  local function show(n)
    return (keep[tonumber(n)]:gsub("[\1\4](%d+)\2", show)) end
  s = s:gsub("^#![^\n]*", ""):gsub("%-%-[^\n]*", hide"\4")
       :gsub("%[%[.-%]%]", hide"\1"):gsub("(([\"'])[^\n]-%2)", hide"\1")
  s = blocks(s):gsub("!=", "~=")
       :gsub("%f[%w_.:]fun%f[^%w_]", "function")
       :gsub("%f[%w_.:]let%f[^%w_]", "local")
  s = sugar(s, "()%f[%w_]function%s+([%w_.:]+%s*%b())%s*=%s*()",
            function(h) return "function "..h.." return " end)
  s = sugar(s, "()\\%s*([%w_,%s]-)%s*%->%s*()",
            function(h) return "function("..h..") return " end)
  return (s:gsub("\3\n", ""):gsub("[\1\4](%d+)\2", show)) end

local function read(f)
  local h = assert(io.open(f)); local s = h:read"*a"; h:close(); return fun(s) end

local function compile(f) return assert((loadstring or load)(read(f), "@"..f)) end

table.insert(package.searchers or package.loaders, 2, function(name)
  local f = name:match"%.fun$" and name       -- require"x.fun" or "x"
            or name:gsub("%.", "/")..".fun"   -- both load ./x.fun
  if io.open(f) then return compile(f), f end end)

if arg and arg[0] and arg[0]:match"fun%.lua$" then
  if arg[1] == "-c" then io.write(read(arg[2]))
  elseif arg[1] then
    local f = table.remove(arg, 1); arg[0] = f; package.loaded.fun = fun
    compile(f)((unpack or table.unpack)(arg))
  else print"usage: lua fun.lua [-c] file.fun [args]" end end
return fun
