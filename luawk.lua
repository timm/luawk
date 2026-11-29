#!/usr/bin/env lua
-- luawk: Lua with braces, comprehensions, and += (c) 2026 Tim Menzies, MIT
--   lua luawk.lua file.lwk [args]   run file.lwk
--   lua luawk.lua -c file.lwk       print the generated Lua
--   require"luawk"                  then require"x" also finds x.lwk
-- One rule: after if/while/for/function/def/else/repeat/do, the first `{`
-- at the same paren depth opens a block. Every other `{` is a table.
-- Also: `for x of t {` is `for _, x in ipairs(t) do`.
--       `let` is `local`; `let f(a) {` is a local function.
--       `x or= e` is `x = x or (e)`, for defaults; also `and=`.
--       `!=` is `~=`.
--       "n=${e}" is ("n="..tostring(e)). `continue` is a goto.
local OPS = {["!="]="~="}
local KW = {["if"]={" then"," end"}, ["elseif"]={" then"," end"},
  ["while"]={" do"," end"}, ["for"]={" do"," end"}, ["function"]={""," end"},
  ["else"]={""," end"}, ["do"]={""," end"}, ["repeat"]={""," "}}
local LONG = {["..."]=1,["..="]=1,["=="]=1,["~="]=1,["!="]=1,["<="]=1,
  [">="]=1,[".."]=1,["+="]=1,["-="]=1,["*="]=1,["/="]=1,
  ["::"]=1,["//"]=1,["<<"]=1,[">>"]=1}
local LOOP  = {["while"]=1, ["for"]=1, ["repeat"]=1}
local WORD  = {["return"]=1, ["and"]=1, ["or"]=1, ["not"]=1, ["in"]=1,
  ["of"]=1}

local function long(s, i)            -- end of [[..]] or [=[..]=] at i, or nil
  local eq = s:match("^%[(=*)%[", i)
  if eq then local _, e = s:find("]"..eq.."]", i, true); return (e or #s)+1 end
end

local function lex(s)                -- string -> list of {text, isSpace}
  local t, i = {}, 1
  while i <= #s do
    local c, j, ws = s:sub(i,i)
    if c:match"%s" then j, ws = s:match("^%s+()", i), true
    elseif s:sub(i,i+1) == "--" then
      j, ws = long(s, i+2) or s:match("^[^\n]*()", i), true
    elseif c == '"' or c == "'" then
      j = i+1
      while j <= #s and s:sub(j,j) ~= c do
        j = j + (s:sub(j,j) == "\\" and 2 or 1) end
      j = j+1
    elseif c == "[" and long(s, i) then j = long(s, i)
    elseif c:match"[%a_]" then j = s:match("^[%w_]+()", i)
    elseif c:match"%d" then j = s:match("^[%w_]*%.?[%w_]*()", i)
    else j = i + (LONG[s:sub(i,i+2)] and 3 or LONG[s:sub(i,i+1)] and 2 or 1) end
    t[#t+1] = {s:sub(i, j-1), ws}; i = j
  end
  return t
end

local function nxt(t, i, d)          -- next non-space token, direction d
  repeat i = i+d until not t[i] or not t[i][2]; return i end

local conv
local function comp(t, i)            -- [e for h if c], [k = v for h if c]
  local m, bal, eq, f, g = i, 0
  repeat local y = t[m][1]
    if y == "[" or y == "(" or y == "{" then bal = bal+1
    elseif y == "]" or y == ")" or y == "}" then bal = bal-1
    elseif bal == 1 and y == "=" and not f then eq = eq or m
    elseif bal == 1 and y == "for" and not f then f = m
    elseif bal == 1 and y == "if" and f then g = m end
    m = m+1 until bal == 0
  m = m-1
  if not f then return "["..conv(t, i+1, m-1).."]", m end
  local body = eq and "_r["..conv(t, i+1, eq-1).."]="..conv(t, eq+1, f-1)
                   or "_r[#_r+1]="..conv(t, i+1, f-1)
  if g then body = "if "..conv(t, g+1, m-1).." then "..body.." end" end
  return "(function() local _r={} for "..conv(t, f+1, (g or m)-1).." do "
         ..body.." end return _r end)()", m
end

local function interp(s)             -- "a${e}b" -> ("a"..tostring(e).."b")
  local q = s:sub(1,1)
  return "("..s:gsub("%${(.-)}", function(e) local t = lex(e)
    return q.."..tostring("..conv(t, 1, #t)..").."..q end)..")" end

function conv(t, a, b)               -- tokens a..b -> Lua text
  local o, blocks, kws, pd, ss, close, cb, i, ofs, forpos, loop, used =
      {}, {}, {}, 0, 1, nil, 0, a, 0, nil, {}, {}
  local function E(s) o[#o+1] = s end
  local function flush()             -- end of `x += e`: not inside a `{`
    if close == pd and cb == #blocks then E")"; close = nil end end
  while i <= b do
    local x, p, n = t[i][1], nxt(t, i, -1), nxt(t, i, 1)
    p, n = p >= a and t[p][1] or nil, n <= b and t[n][1] or nil
    if t[i][2] then
      if x:find"\n" or x:find"^%-%-" then flush(); ss = #o+2 end
      E(x)
    elseif x == "let" and p ~= "." then              -- let x = .., or
      local f = t[nxt(t, nxt(t, i, 1), 1)]           -- let f(..) { : a
      if f and f[1] == "(" then E"local function"    -- local function
        kws[#kws+1] = {"function", pd} else E"local" end
    elseif x == "def" or KW[x] then
      x = x == "def" and "function" or x
      if x == "else" and n == "if" then x = "elseif"; i = nxt(t, i, 1) end
      E(x); kws[#kws+1] = {x, pd}
      if x == "for" then forpos = #o end               -- for x of t { ...
    elseif x == "of" then                            -- ..is ipairs. The
      table.insert(o, (forpos or 0)+1, " _,")        -- vars are already
      E" in ipairs("; pd = pd+1; ofs = ofs+1         -- out: slip in "_,"
    elseif x == "(" or x == ")" then pd = pd + (x == "(" and 1 or -1); E(x)
    elseif x == "{" then
      local k = kws[#kws]
      if ofs > 0 and k and pd == k[2]+1 and p ~= "of" then
        E")"; pd = pd-1; ofs = ofs-1 end             -- close the ipairs(
      k = kws[#kws]
      if k and k[2] == pd then
        kws[#kws] = nil; blocks[#blocks+1] = KW[k[1]][2]
        E(KW[k[1]][1]); ss = #o+1
        loop[#blocks] = LOOP[k[1]] and #o            -- where " do" goes
      else blocks[#blocks+1] = "}"; loop[#blocks] = nil; E"{" end
    elseif x == "}" then
      flush()
      if used[#blocks] then                          -- loop has a continue:
        local at = loop[#blocks]                     -- body in do..end so
        o[at] = o[at].." do"; E" end ::continue::"   -- the label is past
      end                                            -- the body's locals
      used[#blocks] = nil
      local top = assert(table.remove(blocks), "luawk: unbalanced }")
      if top == "}" then E"}" elseif n ~= "else" then E(top); ss = #o+1 end
    elseif x == ";" then flush(); E(x); ss = #o+1
    elseif x:match"^[%+%-%*/]=$" or x == "..=" or (x == "or" or x == "and")
           and n == "=" then                         -- x += e, x or= e
      if n == "=" then x = x.."="; i = nxt(t, i, 1) end
      local lhs = table.concat(o, "", ss):match"^%s*(.-)%s*$"
      E("= "..lhs.." "..x:sub(1,-2).." (")
      close, cb = pd, #blocks
    elseif x == "[" and not (p and (p:match"^[%w_\"']"   -- t[i]
                                    or p:match"[%])}]$") and not WORD[p]) then
      x, i = comp(t, i); E(x)
    elseif x == "continue" and p ~= "." and p ~= ":" and n ~= "=" then
      local j = #blocks
      while j > 0 and not loop[j] do j = j-1 end
      used[assert(j > 0 and j, "luawk: continue outside a loop")] = true
      E"goto continue"
    elseif x:find"^[\"']" and x:find"%${" then E(interp(x))
    else E(OPS[x] or x) end
    i = i+1
  end
  flush()
  while ofs > 0 do E")"; ofs = ofs-1 end  -- [x for x of t]
  return table.concat(o)
end

local function luawk(s)
  local t = lex((s:gsub("^#![^\n]*", ""))); return conv(t, 1, #t) end

local function slurp(f)
  local h = assert(io.open(f)); local s = h:read"*a"; h:close(); return s end

local function compile(f)
  return assert((loadstring or load)(luawk(slurp(f)), "@"..f)) end

local searchpath = package.searchpath or function(name, path) -- 5.1
  for f in path:gmatch"[^;]+" do
    f = f:gsub("%?", (name:gsub("%.", "/")))
    local h = io.open(f); if h then h:close(); return f end end end

package.lwkpath = package.lwkpath or "./?.lwk"
table.insert(package.searchers or package.loaders, 2, function(name)
  local f = searchpath(name, package.lwkpath)
  if f then return compile(f), f end end)

if arg and arg[0] and arg[0]:match"luawk%.lua$" then
  if arg[1] == "-c" and arg[2] then io.write(luawk(slurp(arg[2])))
  elseif arg[1] then
    local f = table.remove(arg, 1); arg[0] = f
    package.loaded.luawk = luawk
    local dir = f:match"^(.*/)" or "./"
    package.lwkpath = dir.."?.lwk;"..dir.."../?.lwk;"..package.lwkpath
    compile(f)((unpack or table.unpack)(arg))
  else print"usage: lua luawk.lua [-c] file.lwk [args]" end
end
return luawk
