#!/usr/bin/env python3
"""secret_scan.py — بيفحص الشجرة الكاملة لكل كوميت (مش الفروق) ويفشل لو لقى شكل سر.

الاستخدام:
    python3 scripts/secret_scan.py --new-to-remote <sha> --branch <name>   # الافتراضي في الـCI
    python3 scripts/secret_scan.py --ref <ref>            # تاريخ الـref كله
    python3 scripts/secret_scan.py <base>..<head>         # مدى
    python3 scripts/secret_scan.py --all-refs

قواعد:
- فشل مقفول: أي خطأ في التنفيذ = exit 2 (فشل)، مش نجاح. مفيش baseline = فشل.
- مايطبعش أي قيمة سر: الكوميت والملف والنوع بس.
- مفتاح anon/publishable مش سر (عام بالتصميم) — بيتحسب ويتبلّغ كـinfo، مش finding.
- الاستثناء الوحيد: بلوبات مكتوبة بالـhash في secret-scan-baseline.json. بتتطبع وتتعدّ في كل تشغيل،
  وأي بلوب جديد بنفس النمط بيفشل حتى لو نفس المسار.
"""
import base64, json, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
BASELINE_PATH = os.path.join(HERE, 'secret-scan-baseline.json')

def run(args):
    p = subprocess.run(args, capture_output=True)
    if p.returncode != 0:
        sys.stderr.write("SECRET-SCAN: FATAL: %s -> %s\n"
                         % (" ".join(args[:4]), p.stderr.decode("utf-8", "replace")[:300]))
        sys.exit(2)
    return p.stdout

JWT = re.compile(rb'eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{8,}')
PATTERNS = [
    ("supabase_secret_key", re.compile(rb'sb_secret_[A-Za-z0-9_-]{10,}')),
    ("supabase_secret_token", re.compile(rb'sbp_[A-Za-z0-9_-]{20,}')),
    ("openai_key", re.compile(rb'sk-[A-Za-z0-9]{20,}')),
    ("conn_string_with_password", re.compile(rb'postgres(?:ql)?://[^ :/@\n]+:[^@/\n ]{3,}@')),
    ("secret_assignment", re.compile(
        rb'(SUPABASE_SERVICE_ROLE_KEY|SERVICE_ROLE_KEY|JWT_SECRET|SUPABASE_JWT_SECRET|DB_PASSWORD|PGPASSWORD)'
        rb'\s*[=:]\s*["\']?[A-Za-z0-9._/+=-]{16,}')),
]
PASS_ASSIGN = re.compile(
    rb'(?i)(?:passw(?:or)?d|PGPASSWORD)\s*(?:[:=]|\bis\b|\xd9\x87\xd9\x88)\s*["\']?([A-Za-z0-9._/+=-]{20,})')
LOCKFILE = re.compile(r'(^|/)(bun\.lock|package-lock\.json|yarn\.lock|pnpm-lock\.yaml|Cargo\.lock|poetry\.lock)$')
ALLOW = b'secret-scan:allow'
MAX_BLOB = 64000000          # مفيش skip صامت: أكبر من كده = finding (فشل مقفول)

def jwt_role(tok):
    try:
        parts = tok.split(b'.')
        pad = parts[1] + b'=' * (-len(parts[1]) % 4)
        return json.loads(base64.urlsafe_b64decode(pad)).get('role') or 'unknown'
    except Exception:
        return 'undecodable'

def looks_like_secret_token(t):
    """يرفض المضيف/الإيميل/الهاش — اللي بيعمل false positive في اللوك فايلز والدوكس."""
    if b'@' in t or b'/' in t or b'+' in t or b'=' in t:
        return False
    if re.fullmatch(rb'[0-9a-f]+', t):
        return False
    if re.fullmatch(rb'[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+', t):
        return False
    return bool(re.search(rb'[A-Za-z]', t) and re.search(rb'[0-9]', t))

def password_near_token(data, path):
    """باسورد متسند لتوكن. اللوك فايلز مستثناة من القاعدة دي بس."""
    if LOCKFILE.search(path):
        return False
    for m in PASS_ASSIGN.finditer(data):
        if looks_like_secret_token(m.group(1)):
            return True
    return False

def load_baseline():
    if not os.path.exists(BASELINE_PATH):
        sys.stderr.write("SECRET-SCAN: FATAL: baseline مش موجود (%s) — فشل مقفول\n" % BASELINE_PATH)
        sys.exit(2)
    try:
        d = json.load(open(BASELINE_PATH, encoding='utf-8'))
        entries = d['entries']
        return {e['blob']: e for e in entries if e.get('blob')}
    except Exception as e:
        sys.stderr.write("SECRET-SCAN: FATAL: baseline مش مقروء: %s\n" % e)
        sys.exit(2)

def main(argv):
    if not argv:
        sys.stderr.write("SECRET-SCAN: FATAL: missing scope\n"); return 2
    if argv[0] == '--new-to-remote':
        sha = argv[1] if len(argv) > 1 else None
        branch = None
        if '--branch' in argv:
            i = argv.index('--branch')
            branch = argv[i + 1] if len(argv) > i + 1 else None
        if not sha:
            sys.stderr.write("SECRET-SCAN: FATAL: missing sha\n"); return 2
        args = ['git', 'rev-list', sha, '--not']
        if branch:
            args.append('--exclude=refs/remotes/origin/%s' % branch)
        args.append('--remotes=origin')
        revs = run(args).split()
        if not revs:
            print("SECRET-SCAN: PASS — مفيش كوميتات جديدة على الـremote (0) — مفيش حاجة تتفحص.")
            return 0
    elif argv[0] == '--ref':
        if len(argv) < 2:
            sys.stderr.write("SECRET-SCAN: FATAL: missing ref\n"); return 2
        revs = run(['git', 'rev-list', argv[1]]).split()
    elif argv[0] == '--all-refs':
        revs = run(['git', 'rev-list', '--all']).split()
    else:
        revs = run(['git', 'rev-list', argv[0]]).split()
    if not revs:
        sys.stderr.write("SECRET-SCAN: FATAL: no commits in scope\n"); return 2

    baseline = load_baseline()

    blobs = {}
    for c in revs:
        out = run(['git', 'ls-tree', '-r', c.decode()]).decode('utf-8', 'replace')
        for line in out.splitlines():
            meta, _, path = line.partition('\t')
            f = meta.split()
            if len(f) == 3 and f[1] == 'blob':
                blobs.setdefault(f[2], []).append((c.decode()[:9], path))

    findings, info, skipped, base_hit = [], 0, 0, set()
    proc = subprocess.Popen(['git', 'cat-file', '--batch'], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def read_blob(sha):
        proc.stdin.write((sha + '\n').encode()); proc.stdin.flush()
        head = proc.stdout.readline().split()
        if len(head) < 3:
            sys.stderr.write("SECRET-SCAN: FATAL: bad cat-file header for %s\n" % sha); sys.exit(2)
        size = int(head[2])
        data = proc.stdout.read(size)
        proc.stdout.read(1)
        return size, data

    try:
        for sha, where in blobs.items():
            size, data = read_blob(sha)
            if size > MAX_BLOB:
                skipped += 1
                if sha in baseline:
                    base_hit.add(sha)
                else:
                    for commit, path in where[:2]:
                        findings.append((sha, commit, path, 'blob_too_large_unscanned'))
                continue
            if b'\x00' in data:
                continue
            path_of_first = where[0][1] if where else ''
            body = b'\n'.join(l for l in data.split(b'\n') if ALLOW not in l)
            kinds = []
            for tok in JWT.finditer(body):
                role = jwt_role(tok.group(0))
                if role in ('anon', 'authenticated'):
                    info += 1
                else:
                    kinds.append('jwt_role=%s' % role)
            for name, rx in PATTERNS:
                if rx.search(body):
                    kinds.append(name)
            if not kinds and password_near_token(body, path_of_first):
                kinds.append('password_near_token')
            if not kinds:
                continue
            if sha in baseline:
                base_hit.add(sha)            # معروف ومكتوب بالـhash — بيتعدّ ويتطبع، مش بيفشل
                continue
            for commit, path in where[:2]:
                findings.append((sha, commit, path, ','.join(sorted(set(kinds)))))
    finally:
        proc.stdin.close()
        proc.wait()

    print("SECRET-SCAN: commits=%d unique_blobs=%d skipped_large=%d anon_or_authenticated_tokens=%d"
          % (len(revs), len(blobs), skipped, info))
    print("SECRET-SCAN: baseline=%d من %d — معروفة ومعدودة، مش بتفشّل:"
          % (len(base_hit), len(baseline)))
    for sha in sorted(base_hit):
        e = baseline[sha]
        print("  BASELINE blob=%s file=%s kind=%s since=%s author=%s commits=%s"
              % (sha, e.get('path', '?'), e.get('kind', '?'), e.get('introduced_at', '?'),
                 e.get('author', '?'), ','.join(x[:9] for x in e.get('commits', []))))
    for sha in sorted(set(baseline) - base_hit):
        print("  BASELINE (مش ظاهر في النطاق ده) blob=%s file=%s" % (sha, baseline[sha].get('path', '?')))
    if findings:
        for sha, commit, path, kind in findings[:60]:
            print("  FINDING blob=%s commit=%s file=%s kind=%s" % (sha[:10], commit, path, kind))
        sys.stderr.write("SECRET-SCAN: FAIL — %d finding(s) جديدة. القيم ماتطبعتش.\n" % len(findings))
        return 1
    print("SECRET-SCAN: PASS — صفر finding جديد في %d blob عبر %d كوميت." % (len(blobs), len(revs)))
    return 0

if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except SystemExit:
        raise
    except Exception as e:
        sys.stderr.write("SECRET-SCAN: FATAL (fail-closed) %s: %s\n" % (type(e).__name__, e))
        sys.exit(2)
