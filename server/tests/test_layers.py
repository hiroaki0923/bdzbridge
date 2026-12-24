"""What each part of the server may import, read from the source."""
from __future__ import annotations

import ast
from pathlib import Path

PACKAGE = Path(__file__).resolve().parents[1] / "bdzbridge"


def imported(path: Path) -> set[str]:
    """Every module a file imports, and each name it imports from one as a module of it too, relative imports
    resolved against the file's own package."""
    package = path.relative_to(PACKAGE.parent).with_suffix("").parts[:-1]
    names: set[str] = set()
    for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
        if isinstance(node, ast.Import):
            names |= {alias.name for alias in node.names}
        elif isinstance(node, ast.ImportFrom):
            base = ".".join(package[:len(package) - node.level + 1] if node.level else ())
            module = ".".join(part for part in (base, node.module) if part)
            names |= {module} | {f"{module}.{alias.name}" for alias in node.names}
    return names


def importing(paths, module: str) -> list[str]:
    """Those of `paths` that import `module` or a module inside it."""
    return sorted(str(p.relative_to(PACKAGE.parent)) for p in paths
                  if any(name == module or name.startswith(module + ".") for name in imported(p)))


def test_only_the_api_knows_http():
    """Below the API a refusal is an error of the server's own (bdzbridge/errors.py), made an answer in
    api/app.py."""
    outside = [p for p in PACKAGE.rglob("*.py") if PACKAGE / "api" not in p.parents]
    assert importing(outside, "fastapi") == []


def test_what_the_api_stands_on_does_not_import_it():
    """The services, the recorder, the store, the state, the jobs and the errors give their own values,
    which the API shapes for itself."""
    under = [p for part in ("services", "recorder", "store") for p in (PACKAGE / part).rglob("*.py")]
    under += [PACKAGE / name for name in ("state.py", "jobs.py", "errors.py")]
    assert importing(under, "bdzbridge.api") == []
