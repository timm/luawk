# luawk

Lua with braces, comprehensions, `for x of t`, `let`, `+=`, `or=` and
`"${e}"` strings. No `then`, no `do`, no `end`.

luawk is one file, `luawk.lua` (about 150 lines of code). It rewrites a
`.lwk` file into plain Lua, token by token, and runs it. Everything else
is Lua: the same tables, the same libraries, the same speed.

```
def person(name, age) {
  return {name=name, age=age, address={}}       -- tables are still { }
}

who = person("tim", 60)
who.address.street = "Main"                     -- dots, all the way down
who.age += 1

let olds = [p.name for p of {who} if p.age > 40]

for i, name in ipairs(olds) {
  if (i == 1 and name != "") { print("first ${name}") }
  else { print("${i}: ${name}") }
}
```

Why: awk has the right look (`function f(x) { ... }`) but the wrong data.
You cannot return an array, cannot write `who.address.street`, and nested
arrays need tricks. Lua has the right data but a wordy look. luawk is the
awk look on Lua data.

## Install and run

Copy `luawk.lua` somewhere. It needs Lua 5.1 or later (5.1, 5.4, 5.5 and
LuaJIT are tested) and nothing else. One feature, `continue`, needs
LuaJIT or Lua 5.2 and up.

```
lua luawk.lua file.lwk [args]     # run file.lwk
lua luawk.lua -c file.lwk         # print the generated Lua, do not run it
make test                         # run the tests in eg/
```

## The one rule

Lua already uses `{ }` for tables. luawk also uses them for blocks. One
rule tells them apart:

> After `if`, `else`, `while`, `for`, `function`, `def`, `let f(`,
> `repeat` or `do`, the first `{` at the same paren depth opens a block.
> Every other `{` is a table.

So in `if (x) { y = {1, 2} }` the first brace is a block and the second is
a table. In `f(function(a) { return {a} })` the same thing holds, inside
the call.

## What luawk adds to Lua

| You write | Lua gets |
|---|---|
| `def f(a, b) { ... }` | `function f(a, b) ... end` |
| `let f(a) { ... }` | `local function f(a) ... end` |
| `let x = 1` | `local x = 1` |
| `function(a) { ... }` | `function(a) ... end` |
| `if (c) { ... }` | `if (c) then ... end` |
| `} else if (c) { ... }` | `elseif (c) then ...` |
| `} else { ... }` | `else ... end` |
| `while (c) { ... }` | `while (c) do ... end` |
| `for i = 1, n { ... }` | `for i = 1, n do ... end` |
| `for k, v in pairs(t) { ... }` | `for k, v in pairs(t) do ... end` |
| `for x of t { ... }` | `for _, x in ipairs(t) do ... end` |
| `repeat { ... } until c` | `repeat ... until c` |
| `do { ... }` | `do ... end` |
| `a != b` | `a ~= b` |
| `x += e` (also `-=` `*=` `/=` `..=`) | `x = x + (e)` |
| `x or= e` | `x = x or (e)`: a default, set only if `x` is nil or false |
| `x and= e` | `x = x and (e)`: stays true only while every `e` holds |
| `"n=${e}"` | `("n="..tostring(e))`, in `"` or `'` strings |
| `continue` | `goto continue`, to a label at the loop's end |
| `[e for h]` | a new list of `e`, one per turn of `for h` |
| `[e for h if c]` | the same, keeping only turns where `c` holds |
| `[k = v for h]` | a new table with `t[k] = v` per turn |

Parens around conditions are optional: `if x > 1 { ... }` also works.

### Functions

`def` is short for `function`, and makes a global (or a field: methods
are plain Lua). `let f()` makes a local function, and `let x = 1` a
local variable. Logic is Lua's words: `and`, `or`, `not`. The one
symbol kept is `!=`.

```
let Num = {}
def Num.add(i, x) { i.n += 1; i.sum += x }      -- call as num:add(3)
```

The awk habit of declaring locals as extra parameters works unchanged,
because Lua parameters are locals:

```
def mean(t,    n, sum) {
  n, sum = 0, 0
  for x of t { n += 1; sum += x }
  return sum / n
}
```

Defaults for optional arguments are one line each:

```
def range(lo, hi, step) {
  step or= 1
  return [i for i = lo, hi, step]
}
```

Functions return tables, because Lua functions return anything.

### Strings

In a `"` or `'` string, `${e}` is replaced by `tostring(e)`. `e` is any
luawk expression, so `"${n != 0 and sum / n or 0}"` works. `[[long
strings]]` are left raw, so use them for a literal `${`.

```
print("${name} is ${age}, mean ${mu}")
```

### continue

`continue` skips to the next turn of the innermost `for`, `while` or
`repeat`. It becomes a Lua `goto`, so it needs LuaJIT or Lua 5.2 and
up. Stock Lua 5.1 has no `goto`.

```
for line in io.lines(file) {
  if line:match"^#" { continue }
  print(line)
}
```

A loop that uses `continue` has its body wrapped in `do ... end`. So in
`repeat { ... } until c`, the `c` cannot see the body's locals.

### Comprehensions

The header after `for` is any Lua `for` header.

```
squares = [x * x for x = 1, 10]
evens   = [x for x of t if x % 2 == 0]
lens    = [w = #w for w of words]               -- a dictionary
lines   = [s for s in io.lines(file)]
```

A comprehension becomes a small function that builds and returns a table.
That costs one closure per use. Inside a hot loop, write the loop by hand.

## Line numbers are kept

A `.lwk` file and its Lua have the same number of lines, and each
statement stays on its own line. An error on line 27 of the Lua is an error
on line 27 of your file. Error messages name the `.lwk` file:

```
lua: demo.lwk:27: attempt to index a nil value (field 'address')
```

One soft spot: inside a comprehension that spans several lines, the
reported line can be off by a line or two. Lines after it are exact.
`eg/test.lwk` checks the line counts of every `.lwk` file in this repo.

## Modules

A `.lwk` file ends with `return {...}`, like a Lua module. When a program
is started with `lua luawk.lua main.lwk`, `require "x"` also finds
`x.lwk`. It looks next to `main.lwk`, one directory up, and in the current
directory (edit `package.lwkpath` to change that).

From plain Lua, load luawk first:

```
require "luawk"                   -- adds the .lwk searcher
local enuf = require "enuf"       -- finds enuf.lwk
```

`require "luawk"` also returns the translator, a function from luawk text
to Lua text.

## Things to know

1. **Braces are required.** Lua's `then ... end` is not accepted for a
   block. That is the point.
2. **In a `for`, `if` or `while` header, call with parens.** Write
   `for _, x in ipairs({1, 2}) {`, not `ipairs{1, 2} {`. Without the
   parens the table looks like the block.
3. **`x += e`, `x or= e` and `x and= e` end at the end of the line**,
   or at a `;`, `}` or comment. The translator closes the `(e)` there.
4. **`[[` is still a Lua long string.** For a comprehension inside a
   comprehension, write `[ [`.
5. **Comments are `--`.** `#t` is still the length of `t`.
6. **Patterns are Lua patterns**, not regular expressions. Strings join
   with `..`, not by sitting next to each other.
7. **A `}` ends `${`.** Write `${f({1})}` as `${f(one)}` with a local
   named `one`, and do not put the string's own quote inside `${}`.
8. **Logic is words.** `and`, `or`, `not`; luawk has no `&&`, `||`
   or `!`. `!=` (or Lua's own `~=`) is not-equal.
9. **`let` and `continue` are taken.** Do not name a variable either
   one (a field such as `t.let` is fine).
10. **Initialize your variables.** An unset name is `nil`, not `""` or `0`.
11. **No `$1`, no `/pattern/ { action }`.** For that, loop:
   `for line in io.lines() { ... }`.
12. **Translation is by token, not by grammar.** luawk does not check your
   program. Lua does, and it reports the right line.

## What is in this repo

| File | What |
|---|---|
| `luawk.lua` | the translator and runner |
| `md.lwk` | markdown to html, about 100 lines |
| `enuf.lwk` | random forests: a port of [enuf.py](https://github.com/timm/enuf) |
| `eg/hello.lwk` | a first example |
| `eg/test.lwk` | tests for the translator |
| `eg/enuf_demo.lwk`, `eg/enuf_test.lwk` | demo and tests for `enuf.lwk` |
| `data/` | the two csv files from enuf |
| `docs/index.html` | this page, made by `make docs` |

### md.lwk

```
lua luawk.lua md.lwk README.md > docs/index.html
```

It handles headings, paragraphs, fenced code, `-` and `1.` lists, `>`
quotes, tables, rules, and inline code, bold, italic, links and images.
Lists are flat (no nesting).

### enuf.lwk

A port of `enuf.py`, function for function. With the same seed it grows
the same trees:

```
$ lua luawk.lua eg/enuf_demo.lwk
data/diabetes.csv      auc 93.49   (768 rows, train on all, test on all)
```

The AUC is the same as Python's to the last bit (93.48913634950249).
Regression forests agree to about 1e-13; the gap is Python's `sum`, which
adds floats with error compensation.

Two changes from the Python: labels run 1..n with 0 for unknown (Python:
0..n-1 and -1), because Lua lists start at 1; and `Tbl:add(row, -1)`
removes a row by identity, not by equal contents.

### Runtimes

Time for the demo above: read 768 rows, grow 30 trees, score them. Best of
7 runs, whole process, on a 2-core cloud Linux box.

| Run | Seconds |
|---|---|
| `python3 demo.py` (CPython 3.13, enuf.py) | 0.40 |
| `lua luawk.lua eg/enuf_demo.lwk` (Lua 5.4) | 0.51 |
| the same under LuaJIT 2.1 | 0.20 |

Translating `enuf.lwk` to Lua takes under 0.01 seconds of that.

Read these with care. The Lua interpreters here were the ones bundled in
the Python `lupa` package, not stock `lua` and `luajit` binaries, and each
Lua run paid about 0.02 seconds to start Python first. PyPy was not
measured. Run `make time` on your own machine.

## How it works

`luawk.lua` has four parts.

1. `lex` cuts the source into tokens. Strings, long strings, comments and
   white space are each one token, so nothing inside them is touched.
2. `conv` walks the tokens once. It keeps a paren depth, a stack of
   pending keywords (to apply the one rule), and a stack of open braces
   (so each `}` knows if it closes a block or a table). All other tokens
   pass through as they are, which is why line numbers survive.
3. `comp` handles `[ ... for ... ]`. A `[` that follows a name, a string,
   `)`, `]` or `}` is an index. Any other `[` is checked for a `for`.
4. `interp` handles `"${e}"`: it cuts each `e` out of the string, runs it
   through `lex` and `conv` like any other code, and joins the pieces
   with `..`.

## License

MIT. See `LICENSE.md`.
