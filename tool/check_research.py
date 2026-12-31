"""Validate private evidence in place without fetching or modifying originals."""

from hashlib import sha256
import os
from pathlib import Path
from subprocess import check_output

# Three preserved GM36 references point to originals captured by other studies.
# Resolve only these paths, and require the owning manifest to agree as well.
SHARED_ORIGINALS = {
    ("gm36-libraries", "../protocol/fredzo/Hughes&KettnerRemote/resources/factory.gm36"),
    ("gm36-parameters", "../gm36-protocol/midthread.html"),
    ("gm36-parameters", "../manual/hk-midi.html"),
}


def evidence_root(project: Path) -> Path:
    """Canonicalize parent directories but leave the root link check intact."""
    selected = os.environ.get("OPENMEISTER_RESEARCH") or ".research"
    # Normalize a sibling path such as /work/OpenMeister40/../.research.
    # macOS temporary paths can start at /var, an alias of /private/var.
    # Resolve that prefix but never hide a symlink at the evidence root.
    candidate = Path(os.path.abspath(project / selected))
    return candidate.parent.resolve() / candidate.name


def entries(manifest: Path):
    """Read only conventional SHA-256 manifest entries. Never run shell input."""
    if manifest.is_symlink() or not manifest.is_file():
        raise ValueError(f"Expected a regular manifest at {manifest}")
    for number, line in enumerate(manifest.read_text().splitlines(), 1):
        fields = line.split(maxsplit=1)
        if (len(fields) != 2 or len(fields[0]) != 64 or
                any(c not in "0123456789abcdef" for c in fields[0])):
            raise ValueError(f"Invalid hash entry at {manifest} line {number}")
        yield fields[0], fields[1]


def _resolve(manifest: Path, name: str, digest: str, evidence: Path) -> Path:
    folder = manifest.parent.resolve(strict=True)
    if not folder.is_relative_to(evidence) or Path(name).is_absolute():
        raise ValueError(f"Path outside evidence in {manifest}")
    if (str(folder.relative_to(evidence)), name) in SHARED_ORIGINALS:
        # Do not follow arbitrary parent paths or trust a reference on its own.
        original = Path(*Path(name).parts[1:])
        owner = evidence / original.parts[0]
        if owner.is_symlink():
            raise ValueError(f"Invalid shared evidence directory in {manifest}")
        relative = original.relative_to(owner.name)
        if not any(Path(n) == relative and d == digest
                   for d, n in entries(owner / "SHA256SUMS")):
            raise ValueError(f"Missing owner hash for {name}")
        path = owner / relative
        folder = owner
    elif ".." in Path(name).parts:
        raise ValueError(f"Invalid parent path in {manifest}")
    elif Path(name).parts[:1] == (".research",):
        # Some historical audits ran shasum from the checkout root.
        path = evidence.joinpath(*Path(name).parts[1:])
    else:
        path = folder / name
    resolved = path.resolve(strict=True)
    if (not resolved.is_relative_to(folder) or not resolved.is_file()
            or resolved != path):
        raise ValueError(f"Invalid evidence file in {manifest}: {name}")
    return resolved


def verify(manifest: Path, evidence: Path) -> int:
    """Check one manifest, including duplicates and links outside its scope."""
    files = set()
    for digest, name in entries(manifest):
        path = _resolve(manifest, name, digest, evidence)
        if path in files:
            raise ValueError(f"Duplicate entry in {manifest}: {name}")
        with path.open("rb") as handle:
            actual = sha256()
            for block in iter(lambda: handle.read(1024 * 1024), b""):
                actual.update(block)
        if actual.hexdigest() != digest:
            raise ValueError(f"Digest mismatch for {path}")
        files.add(path)
    if not files:
        raise ValueError(f"Empty manifest at {manifest}")
    return len(files)


def main() -> None:
    root = Path(__file__).resolve().parents[1]
    evidence = evidence_root(root)
    excluded = [".research", "Builds"]
    if evidence.is_relative_to(root):
        excluded.append(str(evidence.relative_to(root)))
    if check_output(["git", "--literal-pathspecs", "ls-files", "--", *excluded], cwd=root):
        raise SystemExit("Tracked evidence or build products found")
    if evidence.is_symlink():
        raise SystemExit("The evidence root must be a local directory")
    manifests = sorted(evidence.rglob("SHA256SUMS"))
    if not manifests:
        raise SystemExit("No private evidence manifests are present")
    count = sum(verify(manifest, evidence) for manifest in manifests)
    print(f"{count} entries across {len(manifests)} manifests verified")


if __name__ == "__main__":
    main()
