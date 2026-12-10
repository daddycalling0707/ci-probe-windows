"""Remove the AI avatar from the Shadish PC build tree.

The avatar arrives through 28-patch-v118.py: it copies avatar_pc.py plus the
avatar image pack into app-source, adds `import avatar_pc` call sites to app.py
and adds ('avatar', 'avatar') to build.spec. This script removes all of it after
the patch chain has run. Every removal is asserted; if anything does not match
it exits non-zero instead of shipping a build with a face in it.
"""
import os, re, sys, shutil, py_compile

root = sys.argv[1] if len(sys.argv) > 1 else 'app-source'
app = os.path.join(root, 'app.py')
spec = os.path.join(root, 'build.spec')

def indent_of(line):
    return len(line) - len(line.lstrip())

def is_avatar_try(lines, i):
    ind = indent_of(lines[i])
    j = i + 1
    while j < len(lines) and not lines[j].strip():
        j += 1
    if j >= len(lines):
        return False
    first = lines[j].strip()
    return first == 'import avatar_pc' or first.startswith('avatar_pc.')

def strip_avatar_blocks(lines):
    removed = 0
    changed = True
    while changed:
        changed = False
        i = 0
        while i < len(lines):
            if lines[i].strip() == 'try:' and is_avatar_try(lines, i):
                ind = indent_of(lines[i])
                j = i + 1
                while j < len(lines):
                    st = lines[j].strip()
                    if st and indent_of(lines[j]) == ind and (st.startswith('except') or st.startswith('finally')):
                        break
                    j += 1
                k = j + 1
                while k < len(lines):
                    st = lines[k].strip()
                    if st and indent_of(lines[k]) <= ind:
                        break
                    k += 1
                del lines[i:k]
                removed += 1
                changed = True
                break
            i += 1
    return lines, removed

lines = open(app, encoding='utf-8').read().splitlines(keepends=True)
lines, n = strip_avatar_blocks(lines)
print('AVATAR_BLOCKS_REMOVED=%d' % n)

left = [ln.strip() for ln in lines if 'avatar_pc' in ln]
if left:
    for ln in left:
        print('LEFTOVER: ' + ln)
    raise SystemExit('avatar_pc references remain in app.py after block removal')
open(app, 'w', encoding='utf-8').write(''.join(lines))

removed = []
for rel in ('avatar_pc.py', os.path.join('ci', 'test_avatar_pc.py')):
    p = os.path.join(root, rel)
    if os.path.exists(p):
        os.remove(p)
        removed.append(rel)
pack = os.path.join(root, 'avatar')
if os.path.isdir(pack):
    shutil.rmtree(pack)
    removed.append('avatar/')
print('AVATAR_FILES_REMOVED=' + (','.join(removed) if removed else 'none'))

s = open(spec, encoding='utf-8').read()
s2 = s.replace(", ('avatar', 'avatar')]", "]")
if s2 != s:
    open(spec, 'w', encoding='utf-8').write(s2)
    print('BUILD_SPEC_AVATAR_ENTRY_REMOVED=1')
else:
    print('BUILD_SPEC_AVATAR_ENTRY_REMOVED=0')

bad = []
for rel in ('app.py', 'build.spec', 'webview_ui.py', 'launcher.py'):
    p = os.path.join(root, rel)
    if os.path.exists(p):
        t = open(p, encoding='utf-8', errors='replace').read()
        for pat in ('avatar_pc', 'draw_face', 'face_btn', 'face_enabled', "('avatar', 'avatar')"):
            if pat in t:
                bad.append(rel + ':' + pat)
for dirpath, dirnames, filenames in os.walk(root):
    for f in filenames:
        if re.search(r'(?i)^avatar.*\.(png|jpg|jpeg|gif|webp)$', f) or 'portrait' in f.lower():
            bad.append(os.path.join(dirpath, f))
if bad:
    raise SystemExit('avatar traces remain: ' + '; '.join(bad))

py_compile.compile(app, doraise=True)
print('AVATAR_STRIPPED_OK app.py compiles, no avatar code, no avatar assets, no build.spec entry')
