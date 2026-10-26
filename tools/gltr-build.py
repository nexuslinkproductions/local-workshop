#!/usr/bin/env python3
"""gltr-build.py - one lever for every transition shader the quests view can pick.

A gl-transitions file is a body with one contract: `vec4 transition(vec2 uv)`
reading `getFromColor(uv)`, `getToColor(uv)` and `progress` (0..1). That is the
same contract a Qt ShaderEffect with two ShaderEffectSource inputs has, so the
port is the wrapper, not the 8 bodies. This script owns the wrapper:

    shaders/gltr/src/<Name>.glsl     vendored MIT source, headers intact
          |
          +-- shaders/gltr/<Name>.frag       Qt 6 Vulkan-style GLSL (one uniform: progress)
          |        +-- shaders/gltr/<Name>.frag.qsb   via tools/qsb.sh
          +-- shaders/gltr/<Name>.es.frag    WebGL1/GLSL ES 100, for the preview strip
                                              (same body, so the strip previews what ships)

Parameters are baked at generation time from each file's own `// = value`
default ("uniform vec2 direction; // = vec2(1.0, 0.0)") except where BAKED below
overrides one for the 420 x 154 card. Nothing is a runtime uniform except
progress, so the QML side has no per-shader parameter plumbing.

Usage:
    tools/gltr-build.py                 # write .frag, .es.frag and .qsb for every source
    tools/gltr-build.py --check         # regenerate in memory, exit 1 on any drift
    tools/gltr-build.py --list          # names, in the order the picker shows them
    tools/gltr-build.py --only WipeLeft

Exit: 0 ok, 1 a shader failed or drifted, 2 usage or missing source, 3 no qsb.
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
GLTR = os.path.join(ROOT, 'nexuslink.hud', 'v5', 'live', 'shaders', 'gltr')
SRC = os.path.join(GLTR, 'src')

# The picker's order, and the only files this script will bake. Adding a name
# here plus its vendored .glsl is the whole cost of a tenth transition.
#
# Order is the picker's: the default first, then the two other recommendations,
# then the rest of the digital set, then Slide (the plain push) last, because it
# is an option and never the default.
NAMES = [
    'ScanlineReveal',
    'DataColumnWipe',
    'LuminanceKey',
    'RGBSplitTear',
    'HologramFlicker',
    'NoiseDissolve',
    'Hexagonalize',
    'GlitchDisplace',
    'Slide',
]

# Baked parameter overrides. Slide's body defaults to a vertical push
# (vec2(0, 1)); the quest seam it replaces moved horizontally (old out left,
# new in from the right), so direction (1, 0) keeps that read: sampling at
# uv + progress * (1, 0) slides the content left.
BAKED = {
    'Slide': {'direction': 'vec2(1.0, 0.0)'},
}

UNIFORM_DEFAULT = re.compile(
    r'^uniform\s+(?P<type>[A-Za-z0-9]+)\s+(?P<name>\w+)\s*;\s*//\s*=\s*(?P<value>.+?)\s*$')

QT_PROLOGUE = """\
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

// One uniform, because every parameter is baked as a const below. Qt binds
// srcOld to sampler unit 1 and srcNew to unit 2 in declaration order, so QML
// only has to name the two ShaderEffectSource items srcOld / srcNew.
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float progress;
};

layout(binding = 1) uniform sampler2D srcOld;
layout(binding = 2) uniform sampler2D srcNew;

// The block has no instance name, so its members (qt_Opacity, progress) are
// globals. That is what lets a gl-transitions body read `progress` verbatim.
vec4 getFromColor(vec2 uv) { return texture(srcOld, uv); }
vec4 getToColor(vec2 uv) { return texture(srcNew, uv); }

// The card's aspect, which gl-transitions' own wrapper supplies as `ratio`:
// Hexagonalize reads it to keep its grid square in screen space. 420 x 154
// room px, the quest slot.
const float ratio = 2.7272727;
"""

ES_PROLOGUE = """\
#ifdef GL_ES
precision highp float;
#endif
varying vec2 qt_TexCoord0;
uniform sampler2D srcOld;
uniform sampler2D srcNew;
uniform float progress;
uniform float qt_Opacity;

vec4 getFromColor(vec2 uv) { return texture2D(srcOld, uv); }
vec4 getToColor(vec2 uv) { return texture2D(srcNew, uv); }

// Same aspect as the Qt wrapper: the preview canvas is the same 420 x 154 at
// 2x, so a body that reads `ratio` lays out identically in both.
const float ratio = 2.7272727;
"""


def read_source(name):
    path = os.path.join(SRC, name + '.glsl')
    if not os.path.isfile(path):
        raise SystemExit('gltr-build: no source for %s at %s' % (name, path))
    return open(path, encoding='utf-8').read()


def split_source(text):
    """(header comment lines, body lines). The vendored author/license block
    stays at the top of every generated file, verbatim."""
    lines = text.splitlines()
    i = 0
    while i < len(lines) and (not lines[i].strip() or lines[i].lstrip().startswith('//')):
        i += 1
    return lines[:i], lines[i:]


def bake_params(name, body):
    """Turn each documented `uniform x y; // = v` into a const at its own
    position, applying BAKED overrides. Returns the body with substitutions."""
    out, baked = [], 0
    over = BAKED.get(name, {})
    for line in body:
        m = UNIFORM_DEFAULT.match(line)
        if m:
            value = over.get(m.group('name'), m.group('value'))
            # GLSL 440 converts a bare integer to a float const on assignment,
            # GLSL ES 100 does not ("cannot convert from const int to const
            # highp float"). Hexagonalize declares `uniform float
            # horizontalHexagons; // = 20`, so the decimal is added here and
            # both wrappers get the same source.
            if m.group('type') == 'float' and re.fullmatch(r'-?[0-9]+', value):
                value = value + '.0'
            out.append('const %s %s = %s;' % (m.group('type'), m.group('name'), value))
            baked += 1
        else:
            out.append(line)
    return out, baked


def body_only(lines):
    """Drop the doc comment lines that sat above a baked parameter: they read as
    documentation for a value that is now a const, and the const is its own doc."""
    return [ln for ln in lines if not ln.lstrip().startswith('// @param')]


def qt_frag(name):
    text = read_source(name)
    header, body = split_source(text)
    body, baked = bake_params(name, body)
    body = body_only(body)
    head = body_only(list(header))
    head.append('// Generated by tools/gltr-build.py from shaders/gltr/src/%s.glsl' % name)
    head.append('// (%d parameter(s) baked as const). Do not edit: rerun the generator.' % baked)
    head.append('//')
    head.append('// Qt contract: qt_TexCoord0 in, fragColor out, one input sampler per')
    head.append('// card state, one float progress 0 = old only, 1 = new only.')
    return '\n'.join(['#version 440', ''] + head + ['', QT_PROLOGUE] + body + [
        '',
        'void main() {',
        '    fragColor = transition(qt_TexCoord0) * qt_Opacity;',
        '}',
        ''])


def es_frag(name):
    """The same body for WebGL1, so the preview strip renders the shipped maths
    rather than a re-implementation of it."""
    text = read_source(name)
    header, body = split_source(text)
    body, _ = bake_params(name, body)
    body = body_only(body)
    body = [ln.replace('texture(', 'texture2D(') for ln in body]
    head = body_only([ln for ln in header if not ln.lstrip().startswith('// License')])
    head = [ln for ln in head if not ln.lstrip().startswith('// Author')]
    head = [ln for ln in head if not ln.lstrip().startswith('// Description')]
    head = [ln for ln in head if not ln.lstrip().startswith('// Tags')]
    head = [ln for ln in head if ln.strip()]
    head = ['// %s, GLSL ES 100 preview wrapper' % name] + head
    # No #version line: GLSL ES 1.00 does not take one and WebGL1 rejects it.
    return '\n'.join(head + ['', ES_PROLOGUE] + body + [
        '',
        'void main() {',
        '    gl_FragColor = transition(qt_TexCoord0) * qt_Opacity;',
        '}',
        ''])


def write(path, text, check):
    old = None
    if os.path.isfile(path):
        old = open(path, encoding='utf-8').read()
    if check:
        if old != text:
            print('DRIFT %s' % os.path.relpath(path, ROOT))
            return False
        return True
    if old == text:
        return True
    with open(path, 'w', encoding='utf-8') as fh:
        fh.write(text)
    print('WROTE %s (%d B)' % (os.path.relpath(path, ROOT), len(text)))
    return True


def bake_qsb(name, check):
    """Bake one pack. In check mode it bakes to a temp file and compares, so
    --check never writes into the tree it is checking."""
    frag = os.path.join(GLTR, name + '.frag')
    qsb = frag + '.qsb'
    if not check:
        r = subprocess.run([os.path.join(HERE, 'qsb.sh'), frag, qsb],
                           capture_output=True, text=True)
        if r.returncode != 0:
            print('QSB FAIL %s: %s' % (name, (r.stdout + r.stderr).strip()))
            return False
        print('QSB  %s.frag.qsb %d B' % (name, os.path.getsize(qsb)))
        return True

    on_disk = open(qsb, 'rb').read() if os.path.isfile(qsb) else None
    tmp = os.path.join(tempfile.gettempdir(), 'gltr-%s.frag.qsb' % name)
    r = subprocess.run([os.path.join(HERE, 'qsb.sh'), frag, tmp],
                       capture_output=True, text=True)
    ok = True
    if r.returncode != 0:
        print('QSB FAIL %s: %s' % (name, (r.stdout + r.stderr).strip()))
        ok = False
    else:
        baked = open(tmp, 'rb').read()
        if on_disk != baked:
            print('DRIFT %s.frag.qsb (%d B baked, %d B on disk)'
                  % (name, len(baked), len(on_disk or b'')))
            ok = False
    if os.path.exists(tmp):
        os.remove(tmp)
    return ok


def main(argv):
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument('--check', action='store_true')
    ap.add_argument('--list', action='store_true')
    ap.add_argument('--only', action='append', default=[])
    ap.add_argument('--no-qsb', action='store_true')
    a = ap.parse_args(argv)

    if a.list:
        print('\n'.join(NAMES))
        return 0
    names = a.only or NAMES
    unknown = [n for n in names if n not in NAMES]
    if unknown:
        print('gltr-build: unknown name(s) %s; known: %s'
              % (', '.join(unknown), ', '.join(NAMES)))
        return 2
    if not os.path.isfile(os.path.join(HERE, 'qsb.sh')) and not a.no_qsb:
        print('gltr-build: no tools/qsb.sh')
        return 3

    ok = True
    for name in names:
        ok &= write(os.path.join(GLTR, name + '.frag'), qt_frag(name), a.check)
        ok &= write(os.path.join(GLTR, name + '.es.frag'), es_frag(name), a.check)
        if not a.no_qsb and not a.check:
            ok &= bake_qsb(name, False)
        elif not a.no_qsb and a.check:
            ok &= bake_qsb(name, True)
    print('%s: %d shader(s) %s' % (os.path.relpath(__file__, ROOT), len(names),
                                   'clean' if ok else 'DRIFTED'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
