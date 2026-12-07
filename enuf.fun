-- vim: set ts=2 sw=2 sts=2 et cc=75:
-- enuf.fun: fun port of enuf.py (github.com/timm/enuf)
-- (c) 2026 Tim Menzies <timm@ieee.org>, MIT license
-- Labels here are 1..n and "?" is 0 (enuf.py: 0..n-1 and -1), since
-- Lua lists start at 1. So "unknown" is always label < 1.
-- One private namespace, so nothing below needs "local": writes
-- land in M, reads fall back to _G. _ENV is 5.2+; setfenv is 5.1
-- and LuaJIT. The module is M itself, returned at the end.
let M = setmetatable({}, {__index=_G})
let _ENV = M; if setfenv then setfenv(1, M) end

help = [[
enuf: lightweight ensemble trees for classification, regression

Options:
  seed=1234567891   random number seed (Park-Miller)
  prudence=0.01     mean gaps under this are never 'different'
  bins=16           labels per numeric column (syms: commonest 15)
  trees=30          trees per forest
  cap=200           rows kept per class (classification)
  rcap=1000         rows kept, total (regression)
  leaf=2            no cut may leave fewer rows than this
  maxd=30           max tree depth
  rf=True           cols per cut: sqrt(|x|); regression |x|/3
  p=2               Minkowski exponent for x-distance
]]
ceil, exp, floor, log = math.ceil, math.exp, math.floor, math.log
sqrt, max, min, abs, inf = math.sqrt, math.max, math.min, math.abs, 1/0
nan = 0/0

-- Root of all things -----------------------------------------------------
fun class(super)         -- k(...) makes an instance, then calls k.init
  let k = {}
  k.__index = k
  return setmetatable(k, {__index = super, __call = fun(_, ...)
    let i = setmetatable({}, k)
    k.init(i, ...)
    return i end})

fun isa(x, k) = type(x) == "table" and getmetatable(x) == k

fun map(t, f)    -- f(x, j) for each x; nils are dropped
  let u = {}
  for j, x in ipairs(t) do u[#u+1] = f(x, j) end
  return u

fun fill(n, f)   -- {f(1), ..., f(n)}
  let u = {}
  for j = 1, n do u[j] = f(j) end
  return u

fun keys(t)
  let u = {}
  for k in pairs(t) do u[#u+1] = k end
  return u

fun sorted(t, lt)
  let u = map(t, \x -> x)
  table.sort(u, lt)
  return u

fun say(x)
  if type(x) == "number" and x != floor(x)
    return (("%.2f"):format(x):gsub("0+$", ""):gsub("%.$", ""))
  if type(x) != "table" then return tostring(x) end
  if #x > 0 then return "[" .. table.concat(map(x, say), ", ") .. "]" end
  return "{" .. table.concat(map(sorted(keys(x)),
                                 \k -> ":" .. k .. " " .. say(x[k])), " ")
             .. "}"

-- config -----------------------------------------------------------------
fun thing(s)
  s = s:match"^%s*(.-)%s*$"
  if s == "True" then return true end
  if s == "False" then return false end
  return tonumber(s) or s

the = {}
for k, v in help:gmatch"([%w_]+)=(%S+)" do the[k] = thing(v) end

-- csv --------------------------------------------------------------------
-- csv rows. Headers start uppercase for numbers. Suffixes !, +, -, and X
-- mark the class, goals to maximize or minimize, and columns to skip.
fun csv(file)
  let rows = {}
  for line in io.lines(file)
    let s = line:gsub("\r", ""):match"^%s*(.-)%s*$"
    if s != ""
      let row = {}
      for v in (s .. ","):gmatch"([^,]*)," do row[#row+1] = thing(v) end
      rows[#rows+1] = row
  return rows

-- Generics ---------------------------------------------------------------
fun adds(vs, col)
  for v of vs do col:add(v) end
  return col

fun yfold(ys, other, inc, u) = ys:fold(other, inc or 1, u or ys)

fun tolabel(col, v) = v == "?" and 0 or col:label(v)

fun xpect(left, right)
  return (left.n * left:div() + right.n * right:div())
         / (left.n + right.n + 1e-32)

fun bisect(t, v, le)   -- how many items of sorted t are < v (or <= v)
  let lo, mid, hi = 1, nil, #t + 1
  while lo < hi
    mid = floor((lo + hi) / 2)
    if t[mid] < v or (le and t[mid] == v) then lo = mid + 1 else hi = mid end
  return lo - 1

-- Column -----------------------------------------------------------------
-- column and target summaries.
Column = class()
fun Column.init(i, txt, at) i.txt, i.at, i.n = txt, at, 0 end

fun Column.add(i, v, inc)
  if v != "?"
    i.n = i.n + (inc or 1)
    i:add_known(v, inc or 1)

fun Column.cuts(i, rows, targets, mk, leaf, out)  -- out: {col,b,score}
  let bins, prefix, total, rest
  bins = fill(#i.labels + 1, \ -> mk())
  for r, row in ipairs(rows)
    let b = row.labels[i.at]
    if b >= 1 then bins[b]:add(targets[r]) end
  prefix, total, rest = mk(), mk(), mk()
  for bin of bins do yfold(total, bin) end
  for b = 1, #bins - 1
    let left, right = i:split_bin(bins[b], prefix, total, rest)
    if min(left.n, right.n) >= leaf
      out[#out+1] = {i, b, xpect(left, right)}

-- Sym --------------------------------------------------------------------
Sym = class(Column)
fun Sym.init(i, txt, at) Column.init(i, txt, at); i.has = {} end

fun Sym.add_known(i, v, inc)
  i.has[v] = (i.has[v] or 0) + inc
  if i.has[v] <= 0 then i.has[v] = nil end -- drop emptied keys

fun Sym.div(i)
  let e = 0
  for _, n in pairs(i.has) do if n > 0 then e = e + n/i.n * log(n/i.n) end end
  return -e / log(2)

fun Sym.mid(i) = nil

fun Sym.labels_for(i, n, rows)
  let txt, ranked
  txt = \v -> type(v) == "number" and ("%.14g"):format(v) or tostring(v)
  ranked = sorted(keys(i.has), fun(a, b)
    if i.has[a] != i.has[b] then return i.has[a] > i.has[b] end
    return txt(a) < txt(b) end)
  return fill(max(0, min(#ranked, n - 1)), \j -> ranked[j])

fun Sym.label(i, v)
  for j, x in ipairs(i.labels) do if x == v then return j end end
  return #i.labels + 1 -- the rare pool

fun Sym.class_labels(i) = i:labels_for(inf)

fun Sym.split_bin(i, bin, prefix, total, rest)
  return bin, yfold(total, bin, -1, rest)

fun Sym.matches(i, label, cut) = label == cut

-- Num --------------------------------------------------------------------
Num = class(Column)
fun Num.init(i, txt, at)
  Column.init(i, txt or "N", at or 1)
  i.mu, i.m2, i.goal = 0, 0, i.txt:match"%-$" and 0 or 1

fun Num.add_known(i, v, inc)
  if i.n <= 0 then i.n, i.mu, i.m2 = 0, 0, 0; return end  -- removed last row
  let d = v - i.mu
  i.mu = i.mu + inc * d / i.n
  i.m2 = max(0, i.m2 + inc * d * (v - i.mu))

fun Num.div(i) = i.n < 2 and 0 or sqrt(i.m2 / (i.n - 1))

fun Num.mid(i) = i.mu

fun Num.fold(i, b, inc, u)
  let n, mu, gap, between
  n = i.n + inc * b.n
  if n <= 0 then u.n, u.mu, u.m2 = 0, 0, 0; return u end
  mu = i.mu + inc * b.n * (b.mu - i.mu) / n
  gap = b.mu - (n < i.n and mu or i.mu)
  between = min(n, i.n) * b.n * gap * gap / max(n, i.n)
  u.m2 = max(0, i.m2 + inc * (b.m2 + between))
  u.mu, u.n = mu, n
  return u

fun Num.norm(i, v)
  let z = (v - i.mu) / (i:div() + 1e-32)
  return 1 / (1 + exp(-1.7 * max(-3, min(3, z))))

fun Num.labels_for(i, n, rows)
  let values, m, out
  values = sorted(map(rows, \row -> row[i.at] != "?" and row[i.at] or nil))
  m, out = #values, {}
  for j = 0, (m > 0 and n or 0) - 1
    let v = values[floor(j * m / n) + 1]
    if v != out[#out] then out[#out+1] = v end
  return out

fun Num.label(i, v) = max(1, bisect(i.labels, v, true))

fun Num.split_bin(i, bin, prefix, total, rest)
  return yfold(prefix, bin), yfold(total, bin, -1)

fun Num.matches(i, label, cut) = label <= cut

-- Targets ----------------------------------------------------------------
Ys = class()
fun Ys.init(i, nk)
  i.nk, i.n, i.has = nk, 0, {}
  for j = 1, nk do i.has[j] = 0 end -- hot spot: loop, not fill

fun Ys.add(i, v)
  if v >= 1
    i.has[v] = i.has[v] + 1
    i.n = i.n + 1

fun Ys.div(i)
  if i.n < 2 then return 0 end
  let e = 0
  for c of i.has do if c > 0 then e = e - c * log(c) end end
  return (e / i.n + log(i.n)) / log(2)

fun Ys.mid(i)
  let best
  for j, c in ipairs(i.has) do if not best or c > i.has[best] then best = j end end
  return best

fun Ys.fold(i, b, inc, u)
  let mine, theirs, out = i.has, b.has, u.has
  for j = 1, #theirs do out[j] = mine[j] + inc * theirs[j] end
  u.n = i.n + inc * b.n
  return u

-- Tables -----------------------------------------------------------------
fun Col(txt, at) = (txt:match"^[A-Z]" and Num or Sym)(txt, at)

Cols = class()
fun Cols.init(i, names)
  i.names, i.x, i.y, i.klass = names, {}, {}, nil
  i.all = map(names, Col)
  for col of i.all
    let suffix = col.txt:sub(-1)
    if suffix != "X"
      let to = suffix:match"[%+%-!]" and i.y or i.x
      to[#to+1] = col
      if suffix == "!" then i.klass = col end

fun Cols.add(i, row)
  for col of i.all do col:add(row[col.at]) end
  return row

Tbl = class()
fun Tbl.init(i, rows)
  i.cols, i._mids = Cols(rows[1]), nil
  i.rows = fill(#rows - 1, \j -> i.cols:add(rows[j + 1]))
  i:labelall()

fun Tbl.add(i, row, inc)   -- grow (inc=1) or shrink (inc=-1) by one row
  inc, i._mids = inc or 1, nil
  if inc > 0
    i.rows[#i.rows+1] = row
  else
    for j, r in ipairs(i.rows)
      if r == row then table.remove(i.rows, j); break end
  for col of i.cols.all do col:add(row[col.at], inc) end
  return row

fun Tbl.labelall(i)
  let cols, klass = map(i.cols.x, \c -> c), i.cols.klass
  i.nk = 0
  for col of cols do col.labels = col:labels_for(the.bins, i.rows) end
  if isa(klass, Sym)
    klass.labels = klass:class_labels()
    cols[#cols+1] = klass
    i.nk = #klass.labels
  for row of i.rows
    row.labels = {}
    for col of cols do row.labels[col.at] = tolabel(col, row[col.at]) end

fun Tbl.disty(i, row)
  let d, n = 0, 0
  for col of i.cols.y
    let v = row[col.at]
    if v != "?"
      d = d + (col:norm(v) - col.goal) ^ 2
      n = n + 1
  return sqrt(d / max(n, 1))

fun mids(tb)   -- cached centroid: one mid per column (false if none)
  tb._mids = tb._mids or map(tb.cols.all, \col -> col:mid() or false)
  return tb._mids

fun gap(col, a, b)   -- 0..1 distance between two values; ? is far
  if a == "?" and b == "?" then return 1 end
  if isa(col, Sym) then return a != b and 1 or 0 end
  if a != "?" then a = col:norm(a) else a = col:norm(b) < .5 and 1 or 0 end
  if b != "?" then b = col:norm(b) else b = a < .5 and 1 or 0 end
  return abs(a - b)

fun distx(tb, row, point)   -- Minkowski x-distance from row to point
  let d, n = 0, 0
  for col of tb.cols.x
    d = d + gap(col, row[col.at], point[col.at]) ^ the.p
    n = n + 1
  return (d / max(n, 1)) ^ (1 / the.p)

-- Sampling ---------------------------------------------------------------
seed = the.seed

fun srand(n) seed = n end

fun rand(n)
  seed = 16807 * seed % 2147483647
  return 1 + floor((n or 1) * seed / 2147483647)

fun shuffle(t)
  let u = {t[1]}
  for j = 2, #t
    let k = rand(j)
    if k < j then u[j] = u[k] else u[j] = t[j] end
    u[k] = t[j]
  return u

fun pick(t, n)
  if not n or n == 0 then n = #t end
  if n >= #t then return map(t, \x -> x) end
  let u = shuffle(t)
  return fill(ceil(n), \j -> u[j])

fun capped(rows, y, n, nk)
  let shuffled, counts, kept
  shuffled = shuffle(rows)
  if not nk
    return fill(min(#shuffled, max(0, floor(n))), \j -> shuffled[j])
  counts, kept = {}, {}
  for row of shuffled
    let label = y(row)
    counts[label] = (counts[label] or 0) + 1
    if counts[label] <= n then kept[#kept+1] = row end
  return kept

-- Tree -------------------------------------------------------------------
-- split search and trees. Numeric cuts use a threshold, symbolic cuts
-- use equality, and unknowns go left.
fun best_cut(xcols, rows, targets, mk, m, leaf)
  let cuts, best = {}, nil
  for col of pick(xcols, m) do col:cuts(rows, targets, mk, leaf, cuts) end
  for c of cuts do if not best or c[3] < best[3] then best = c end end
  return best

Tree = class()
fun Tree.init(i, rows, y, xcols, mk, m, leaf, maxd, lvl)
  lvl = lvl or 0
  let targets = map(rows, \row -> y(row))
  i.ys, i.n, i.yes = adds(targets, mk()), #rows, nil
  if lvl < maxd
    let cut = best_cut(xcols, rows, targets, mk, m, leaf)
    if cut
      i.col, i.v = cut[1], cut[2]
      let yes, no = {}, {}
      for row of rows
        let to = i:goes_left(row) and yes or no
        to[#to+1] = row
      i.yes = Tree(yes, y, xcols, mk, m, leaf, maxd, lvl + 1)
      i.no  = Tree(no,  y, xcols, mk, m, leaf, maxd, lvl + 1)

fun Tree.goes_left(i, row)
  let label = row.labels[i.col.at]
  return label < 1 or i.col:matches(label, i.v)

fun Tree.leaf_of(i, row)
  while i.yes do i = i:goes_left(row) and i.yes or i.no end
  return i

-- Forests ----------------------------------------------------------------
Forest = class()
fun Forest.init(i, tb, rows, y, mk)
  let nk, xcols, m, cap
  mk = mk or \ -> Ys(tb.nk)
  nk, xcols, m = mk().nk, tb.cols.x, nil
  if the.rf and nk then m = ceil(sqrt(#xcols)) end   -- regression: all columns
  cap = nk and the.cap or the.rcap
  if cap and cap != 0 then rows = capped(rows, y, cap, nk) end
  for _ = 1, the.trees
    let sample = the.trees == 1 and rows or pick(rows, floor(#rows / 2))
    i[#i+1] = Tree(sample, y, xcols, mk, m, the.leaf, the.maxd)

fun Forest.vote(i, row)
  let nk, w, h
  nk, w = i[1].ys.nk, #i
  h = fill(nk, \ -> 0)
  for node of i
    let ys = node:leaf_of(row).ys
    for j, c in ipairs(ys.has)
      h[j] = h[j] + (ys.n > 0 and c / ys.n / w or nan)
  return h

fun Forest.votes(i, rows, y) = map(rows, \row -> {y(row), i:vote(row)})

fun Forest.predict(i, row)
  if #i == 0 then return nan end
  let s = 0
  for node of i do s = s + node:leaf_of(row).ys:mid() end
  return s / #i

-- Scoring ----------------------------------------------------------------
fun auc(pos, neg)
  if #pos == 0 or #neg == 0 then return nil end
  table.sort(neg)
  let s = 0
  for p of pos do s = s + (bisect(neg, p) + bisect(neg, p, true)) / 2 end
  return s / (#pos * #neg)

fun aucs(wps)
  let n, weighted = 0, 0
  for j = 1, #wps[1][2]
    let pos, neg = {}, {}
    for wp of wps
      let to = wp[1] == j and pos or neg
      to[#to+1] = wp[2][j]
    let a = auc(pos, neg)
    if a then n, weighted = n + #pos, weighted + #pos * a end
  return 100 * weighted / max(n, 1)

return M            -- everything above, in one table
