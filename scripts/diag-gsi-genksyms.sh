#!/usr/bin/env bash
set -euo pipefail
workspace="${GITHUB_WORKSPACE:-$(pwd)}"
kernel="$workspace/kernel/msm-4.19"
modules="$workspace/oppo-modules"
out="$kernel/out"
if [[ ! -e "$workspace/vendor" ]]; then ln -s "$modules/vendor" "$workspace/vendor"; fi
if [[ -d "$modules/kernel/msm-4.19/techpack" ]]; then
  mkdir -p "$kernel/techpack"
  rsync -a "$modules/kernel/msm-4.19/techpack/" "$kernel/techpack/"
fi
make_args=(
  "O=$out" ARCH=arm64 SUBARCH=arm64 'CC=ccache clang' REAL_CC=clang
  OBJDUMP=aarch64-linux-gnu-objdump CLANG_TRIPLE=aarch64-linux-gnu-
  CLANG_TRIPLE_ARM32=arm-linux-gnueabi- CROSS_COMPILE=aarch64-linux-gnu-
  CROSS_COMPILE_ARM32=arm-linux-gnueabi- HOSTCC=gcc HOSTCXX=g++
  'HOSTCFLAGS=-O2 -Wall -std=gnu89 -fcommon' PYTHON=python3
  'KCFLAGS=-Wno-error -Wno-error=strict-prototypes' DTC_EXT=/usr/bin/dtc
  LOCALVERSION=
)
make -C "$kernel" "${make_args[@]}" vendor/kona-perf_defconfig > /tmp/diag-configure.log 2>&1
make -C "$kernel" "${make_args[@]}" olddefconfig >> /tmp/diag-configure.log 2>&1
sed -i 's/rm -f \$(@D)\/\.tmp_\$(@F) \$(@D)\/\.tmp_\$(@F:.o=.ver);/true;/' "$kernel/scripts/Makefile.build"
make -C "$kernel" "${make_args[@]}" -j"$(nproc)" drivers/platform/msm/gsi/gsi.o > /tmp/diag-gsi.log 2>&1
d="$out/drivers/platform/msm/gsi"
echo "=== .cmd head ==="
head -c 400 "$d/.gsi.o.cmd"; echo
OUTDIR="$out" python3 - "$kernel" "$d" <<'PY'
import os,shlex,subprocess,sys,re
kernel,d=sys.argv[1],sys.argv[2]
cmd=None
with open(os.path.join(d,'.gsi.o.cmd')) as f:
    for line in f:
        if ':=' in line and 'clang' in line and 'gsi.c' in line:
            cmd=line.split(':=',1)[1].strip(); break
print("cmd_len",len(cmd))
toks=shlex.split(cmd)
print("prefix",toks[:4])
try:
    i=toks.index('-c')
except ValueError:
    i=None
print("index -c",i, "tail", toks[-4:])
# find source (last token)
src=toks[-1]
if toks[0].endswith('ccache'):
    comp=toks[:2]; flags=toks[2:i]
else:
    comp=toks[:1]; flags=toks[1:i]
pp=comp+['-E','-D__GENKSYMS__']+flags+[src]
outdir=os.environ['OUTDIR']
print('outdir',outdir)
r=subprocess.run(pp,cwd=outdir,stdout=open('/tmp/gsi.i','w'),stderr=subprocess.PIPE)
print("preprocess rc",r.returncode,"stderr",r.stderr.decode()[:500])
print("gsi.i size",os.path.getsize('/tmp/gsi.i'))
g=subprocess.run([os.path.join(outdir,'scripts/genksyms/genksyms'),'-w','-r','/dev/null'],cwd=outdir,stdin=open('/tmp/gsi.i','rb'),stdout=subprocess.PIPE,stderr=subprocess.PIPE)
print("genksyms rc",g.returncode,"stdout bytes",len(g.stdout),"lines",g.stdout.count(b'\n'))
err=g.stderr.decode(errors='replace')
print("genksyms stderr head:",err[:3000])
out=g.stdout.decode(errors='replace')
print("has target crc:", 'gsi_write_channel_scratch' in out)
open('/tmp/gsi.manual.ver','w').write(out)
ver=os.path.join(d,'.tmp_gsi.ver')
cur=open(ver).read()
print("ver same as manual:", cur==out, "cur lines", cur.count('\n'), "manual lines", out.count('\n'))
print("target crc lines in manual:", [l for l in out.splitlines() if l.startswith('__crc_gsi_write_channel_scratch')])
lines=open('/tmp/gsi.i',errors='replace').read().splitlines()
print("preprocessed lines",len(lines))
for i,l in enumerate(lines):
    if 'gsi_write_channel_scratch' in l and ('EXPORT_SYMBOL' in l or '(' in l and '?' not in l):
        print(i+1, l[:220])
PY
echo "=== preprocessed EXPORT lines ==="
grep -n 'EXPORT_SYMBOL(gsi_write_channel_scratch' /tmp/gsi.i | head -10
echo "=== preprocessed decl lines ==="
grep -n 'gsi_write_channel_scratch(' /tmp/gsi.i | head -10
echo "=== context around function def in gsi.i ==="
n=$(grep -n '^int gsi_write_channel_scratch(' /tmp/gsi.i | head -1 | cut -d: -f1); echo "def line=$n"
if [[ -n "$n" ]]; then sed -n "$((n-6)),$((n+40))p" /tmp/gsi.i; fi
echo "=== symtypes/ver files ==="
ls -la "$d"
