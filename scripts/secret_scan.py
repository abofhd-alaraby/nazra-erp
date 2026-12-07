#!/usr/bin/env python3
"""secret_scan.py — يفحص شجرة كل كوميت (مش الفروق) ويفشل لو لقى شكل سر.

الاستخدام:
    python3 scripts/secret_scan.py <rev-range>     # مثال: origin/main..HEAD
    python3 scripts/secret_scan.py --ref <ref>     # تاريخ الـref كله
    python3 scripts/secret_scan.py --all-refs

قواعد:
- يفشل مقفول: أي خطأ في التنفيذ = exit 2 (فشل)، مش نجاح.
- مايطبعش أي قيمة سر: الكوميت والملف ونوع المطابقة بس.
- مفتاح anon/publishable مش سر (عام بالتصميم) — بيتحسب ويتبلّغ كـinfo، مش finding.
"""
import base64, json, re, subprocess, sys

def run(args):
    p = subprocess.run(args, capture_output=True)
    if p.returncode != 0:
        sys.stderr.write("SECRET-SCAN: FATAL: %s -> %s\n" % (" ".join(args[:3]), p.stderr.decode("utf-8","replace")[:300]))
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
MAX_BLOB = 64000000   # مفيش skip صامت: أي blob أكبر من كده يبقى finding (فشل مقفول)


def jwt_role(tok):
    try:
        parts = tok.split(b'.')
        pad = parts[1] + b'=' * (-len(parts[1]) % 4)
        d = json.loads(base64.urlsafe_b64decode(pad))
        return d.get('role') or 'unknown'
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
    """باسورد متسند لتوكن (PGPASSWORD=x / password: x / الباسورد هو x). اللوك فايلز مستثناة من القاعدة دي بس."""
    if LOCKFILE.search(path.decode('utf-8','replace') if isinstance(path,(bytes,bytearray)) else path):
        return False
    for m in PASS_ASSIGN.finditer(data):
        if looks_like_secret_token(m.group(1)):
            return True
    return False


def main(argv):
    if not argv:
        sys.stderr.write("SECRET-SCAN: FATAL: missing range/--ref\n"); return 2
    if argv[0] == '--ref':
        if len(argv) < 2: sys.stderr.write("SECRET-SCAN: FATAL: missing ref\n"); return 2
        revs = run(['git','rev-list',argv[1]]).split()
    elif argv[0] == '--all-refs':
        revs = run(['git','rev-list','--all']).split()
    else:
        revs = run(['git','rev-list',argv[0]]).split()
    if not revs:
        sys.stderr.write("SECRET-SCAN: FATAL: no commits in scope\n"); return 2

    blobs = {}
    for c in revs:
        out = run(['git','ls-tree','-r',c.decode()]).decode('utf-8','replace')
        for line in out.splitlines():
            meta, _, path = line.partition('\t')
            f = meta.split()
            if len(f) == 3 and f[1] == 'blob':
                blobs.setdefault(f[2], []).append((c.decode()[:9], path))

    findings, info, skipped = [], 0, 0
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
                for commit, path in where[:2]:
                    findings.append((commit, path, 'blob_too_large_unscanned'))
                continue
            if b'\x00' in data:
                continue
            path_of_first = where[0][1] if where else b''
            lines = [l for l in data.split(b'\n') if ALLOW not in l]
            body = b'\n'.join(lines)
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
            if kinds:
                for commit, path in where[:2]:
                    findings.append((commit, path, ','.join(sorted(set(kinds)))))

    finally:
        proc.stdin.close()
        proc.wait()

    print("SECRET-SCAN: commits=%d unique_blobs=%d skipped_large=%d anon_or_authenticated_tokens=%d"
          % (len(revs), len(blobs), skipped, info))
    if findings:
        for commit, path, kind in findings[:60]:
            print("  FINDING commit=%s file=%s kind=%s" % (commit, path, kind))
        sys.stderr.write("SECRET-SCAN: FAIL — %d finding(s). القيم ماتطبعتش.\n" % len(findings))
        return 1
    print("SECRET-SCAN: PASS — صفر finding في %d blob عبر %d كوميت." % (len(blobs), len(revs)))
    return 0

if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except SystemExit:
        raise
    except Exception as e:                      # فشل مقفول: أي انهيار = فشل، مش نجاح
        sys.stderr.write("SECRET-SCAN: FATAL (fail-closed) %s: %s\n" % (type(e).__name__, e))
        sys.exit(2)
