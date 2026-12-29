"""Run a Python buffer and report the value every line produced, as JSON.

Backend of lua/config/live.lua (the Quokka.js idea for Python). Source comes
in on stdin, so unsaved edits count; argv[1] is the buffer's path, argv[2] the
time budget in seconds. A third argument, `auto`, means nobody asked for this
run, so code that could do more than compute is skipped. The AST gets a recording call after each statement:

    seen[num] = i      ->  seen[num] = i; __live__(...)   shows `seen = {2: 0}`
    if x in seen:      ->  if __live_value__(..., x in seen):
    return a, b        ->  return __live_value__(..., (a, b))

Values are captured as text right away, since later lines may mutate them.
"""

# pyright: reportArgumentType=false, reportAssignmentType=false, reportAttributeAccessIssue=false
import ast
import builtins
import json
import os
import reprlib
import signal
import sys
import types

MAX_TEXT = 90
FIRST, LAST = 3, 2


# What an unrequested run may use. Anything else (os, subprocess, requests, a
# sibling module...) could touch files or the network, so it waits for the key.
SAFE_MODULES = set(
    "__future__ _ds abc array bisect cmath collections copy dataclasses datetime decimal enum fractions "
    "functools graphlib heapq itertools math numbers operator queue random re statistics string sys "
    "textwrap threading time types typing".split()
)
UNSAFE_NAMES = {"open", "exec", "eval", "compile", "input", "breakpoint", "__import__", "__builtins__"}


def unsafe(tree):
    """The first thing in the code that does more than compute, or None."""
    for node in ast.walk(tree):
        names = []
        if isinstance(node, ast.Import):
            names = [alias.name for alias in node.names]
        elif isinstance(node, ast.ImportFrom):
            names = ["." if node.level else node.module or "."]
        elif isinstance(node, ast.Name) and node.id in UNSAFE_NAMES:
            return node.id
        for name in names:
            if name.split(".")[0] not in SAFE_MODULES:
                return name
    return None


class Timeout(BaseException):
    pass


class Repr(reprlib.Repr):
    def __init__(self):
        super().__init__(
            maxlevel=4, maxtuple=12, maxlist=12, maxdict=8, maxset=12, maxdeque=12,
            maxfrozenset=12, maxstring=60, maxlong=40, maxother=60,
        )

    def repr_dict(self, x, level):
        # reprlib sorts keys; insertion order is what the code sees.
        if level <= 0:
            return "{...}" if x else "{}"
        parts = []
        for key in x:
            if len(parts) == self.maxdict:
                parts.append("...")
                break
            parts.append(f"{self.repr1(key, level - 1)}: {self.repr1(x[key], level - 1)}")
        return "{" + ", ".join(parts) + "}"

    repr_defaultdict = repr_OrderedDict = repr_Counter = repr_dict

    def repr_instance(self, x, level):
        # Default reprs are just an address: show the fields instead. The
        # level limit keeps cyclic linked lists finite.
        if type(x).__repr__ is object.__repr__ and getattr(x, "__dict__", None):
            name = type(x).__name__
            if level <= 0:
                return f"{name}(...)"
            fields = [f"{k}={self.repr1(v, level - 1)}" for k, v in list(vars(x).items())[:6]]
            return f"{name}({', '.join(fields)})"
        return super().repr_instance(x, level)


show = Repr()


class Line:
    """Values one spot produced: the first few, the last few and a count."""

    def __init__(self):
        self.first, self.last, self.count, self.label = [], [], 0, ""

    def add(self, text):
        self.count += 1
        if len(self.first) < FIRST:
            self.first.append(text)
        else:
            self.last.append(text)
            del self.last[:-LAST]

    def text(self):
        kept = len(self.first) + len(self.last)
        gap = ["…"] if kept < self.count else []
        full = " → ".join(self.first + gap + self.last)
        times = f"  ×{self.count}" if self.count > 1 else ""
        if len(full) > MAX_TEXT and self.count > 1:
            newest = (self.last or self.first)[-1]
            full = f"{self.first[0]} → … → {newest}" if self.count > 2 else full
            if len(full) > MAX_TEXT:
                full = f"… → {newest}"
        elif not gap:
            times = ""
        if len(full) > MAX_TEXT:
            full = full[: MAX_TEXT - 1] + "…"
        return self.label + full + times


values = {}


def record(line, col, text, label=""):
    item = values.setdefault((line, col), Line())
    item.label = label
    item.add(text.replace("\n", "\\n"))


def describe(value):
    try:
        return show.repr(value)
    except Exception as e:
        return f"<{type(value).__name__}: repr raised {type(e).__name__}>"


def live_value(line, col, value):
    record(line, col, describe(value))
    return value


def live_after(line, col, plain, specs, *roots):
    """specs: (label, attribute chain) per root, read after the line ran."""
    out = []
    # One target: name it once (`seen = {} → {2: 0}`), not on every value.
    single = f"{specs[0][0]} = " if len(specs) == 1 and not plain else ""
    for (label, attrs), value in zip(specs, roots):
        try:
            for name in attrs:
                value = getattr(value, name)
        except Exception:
            continue  # `cur.next, cur = prev, None`: cur has no .next anymore
        if isinstance(value, types.ModuleType):
            continue
        out.append(describe(value) if plain or single else f"{label} = {describe(value)}")
    if out:
        record(line, col, ", ".join(out), single)


def live_expr(line, col, value, specs=(), *roots):
    if value is not None:
        record(line, col, describe(value))
    elif specs:
        live_after(line, col, False, specs, *roots)


def chain(node):
    """`self.q[i]` -> ('self.q', 'self', ('q',)); None unless rooted at a name."""
    while isinstance(node, (ast.Subscript, ast.Starred)):
        node = node.value
    label, attrs = node, []
    while isinstance(node, ast.Attribute):
        attrs.append(node.attr)
        node = node.value
    if not isinstance(node, ast.Name):
        # `grid[r].left = x` and friends: fall back to whatever is indexed.
        return chain(node) if isinstance(node, ast.Subscript) else None
    return ast.unparse(label), node.id, tuple(reversed(attrs))


def flatten(target):
    if isinstance(target, (ast.Tuple, ast.List)):
        for item in target.elts:
            yield from flatten(item)
    else:
        yield target


class Instrument(ast.NodeTransformer):
    def call(self, name, node, *args):
        spot = [ast.Constant(node.lineno), ast.Constant(node.col_offset)]
        return ast.copy_location(ast.Call(ast.Name(name, ast.Load()), spot + list(args), []), node)

    def after(self, node, targets):
        flat = [t for target in targets for t in flatten(target)]
        found = list(dict.fromkeys(c for c in map(chain, flat) if c))
        if not found:
            return []
        plain = all(isinstance(t, (ast.Name, ast.Starred)) for t in flat)
        specs = ast.Constant(tuple((label, attrs) for label, _, attrs in found))
        roots = [ast.Name(root, ast.Load()) for _, root, _ in found]
        return [ast.copy_location(ast.Expr(self.call("__live__", node, ast.Constant(plain), specs, *roots)), node)]

    def wrap(self, node):
        return self.call("__live_value__", node, node)

    def visit_Assign(self, node):
        self.generic_visit(node)
        return [node, *self.after(node, node.targets)]

    def visit_AugAssign(self, node):
        self.generic_visit(node)
        return [node, *self.after(node, [node.target])]

    def visit_AnnAssign(self, node):
        self.generic_visit(node)
        return [node, *self.after(node, [node.target])] if node.value else node

    def visit_For(self, node):
        self.generic_visit(node)
        node.body = self.after(node, [node.target]) + node.body
        return node

    visit_AsyncFor = visit_For

    def visit_If(self, node):
        self.generic_visit(node)
        if not isinstance(node.test, ast.Constant):
            node.test = self.wrap(node.test)
        return node

    visit_While = visit_If

    def visit_Return(self, node):
        self.generic_visit(node)
        if node.value:
            node.value = self.wrap(node.value)
        return node

    def visit_Yield(self, node):
        self.generic_visit(node)
        if node.value:
            node.value = self.wrap(node.value)
        return node

    def visit_Expr(self, node):
        value = node.value
        self.generic_visit(node)
        if isinstance(value, (ast.Constant, ast.Yield, ast.YieldFrom, ast.Await)):
            return node
        found = None
        if isinstance(value, ast.Call) and isinstance(value.func, ast.Attribute):
            # `res.append(x)` returns None: show what it changed. For
            # `heapq.heappush(heap, x)` that is the first argument.
            found = [chain(value.func.value)]
            if value.args:
                found.append(chain(value.args[0]) if chain(value.func.value) in MODULES else None)
        found = [c for c in found or [] if c]
        specs = ast.Constant(tuple((label, attrs) for label, _, attrs in found))
        roots = [ast.Name(root, ast.Load()) for _, root, _ in found]
        node.value = self.call("__live_expr__", node, node.value, specs, *roots)
        return node


# Modules whose functions change their first argument in place.
MODULES = {(name, name, ()) for name in ("heapq", "bisect", "random")}


class Stdout:
    """print() output lands on the line that printed it."""

    encoding = "utf-8"

    def __init__(self, path):
        self.path, self.pending = path, {}

    def write(self, text):
        frame = sys._getframe(1)
        while frame and frame.f_code.co_filename != self.path:
            frame = frame.f_back
        line = frame.f_lineno if frame else 1
        *done, rest = (self.pending.get(line, "") + text).split("\n")
        self.pending[line] = rest
        for item in done:
            record(line, 1 << 20, item)
        return len(text)

    def finish(self):
        for line, rest in self.pending.items():
            if rest:
                record(line, 1 << 20, rest)

    def flush(self):
        pass

    def isatty(self):
        return False


def error_line(error, path):
    line, tb = 1, error.__traceback__
    while tb:
        if tb.tb_frame.f_code.co_filename == path:
            line = tb.tb_lineno
        tb = tb.tb_next
    return line


def run(source, path, budget, auto=False):
    try:
        tree = ast.parse(source, path)
        if auto and (reason := unsafe(tree)):
            return {"skip": reason}
        code = compile(ast.fix_missing_locations(Instrument().visit(tree)), path, "exec")
    except (SyntaxError, ValueError) as e:
        return {"syntax": True, "error": {"line": getattr(e, "lineno", None) or 1, "text": f"{type(e).__name__}: {e.args[0]}"}}

    main = types.ModuleType("__main__")
    main.__file__ = path
    sys.modules["__main__"] = main
    builtins.__live__ = live_after
    builtins.__live_value__ = live_value
    builtins.__live_expr__ = live_expr
    sys.argv = [path]
    sys.path[0] = os.path.dirname(path)
    out = sys.stdout = Stdout(path)

    def stop(*_):
        raise Timeout

    error = None
    signal.signal(signal.SIGALRM, stop)
    try:
        signal.setitimer(signal.ITIMER_REAL, budget)
        try:
            exec(code, main.__dict__)
        finally:
            signal.setitimer(signal.ITIMER_REAL, 0)
    except Timeout as e:
        error = {"line": error_line(e, path), "text": f"stopped after {budget:g}s (infinite loop?)"}
    except SystemExit:
        pass
    except BaseException as e:
        detail = str(e)
        error = {"line": error_line(e, path), "text": type(e).__name__ + (f": {detail}" if detail else "")}
    out.finish()

    lines = {}
    for (line, _), item in sorted(values.items()):
        lines.setdefault(line, []).append(item.text())
    return {"lines": [{"line": n, "text": " | ".join(t)} for n, t in lines.items()], "error": error}


def main():
    path, budget = os.path.abspath(sys.argv[1]), float(sys.argv[2])
    source = sys.stdin.buffer.read().decode()
    # Keep the real stdout for the report; anything a child process or C code
    # writes to fd 1 goes nowhere instead of corrupting the JSON.
    report = os.fdopen(os.dup(1), "w")
    null = os.open(os.devnull, os.O_RDWR)
    os.dup2(null, 0)
    os.dup2(null, 1)
    json.dump(run(source, path, budget, "auto" in sys.argv[3:]), report)
    report.flush()
    os._exit(0)  # never wait on threads the buffer started


main()
