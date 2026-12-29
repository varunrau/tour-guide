#!/usr/bin/env python3
"""Draws the app icon, the launch screen and the city stamps from scene.glsl, straight into the app's assets.

    CHROME=/path/to/chrome python3 scripts/art/draw.py [icon launch london rome ...]

Each is a small 3D model in the shader, picked by its number, lit by one low light and drawn in flat colors.
To add a city, add its model, camera and light to the shader and its colors here.
"""
import json, os, pathlib, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).parent
ASSETS = HERE.parent.parent / 'ios/TourGuide/Assets.xcassets'
CHROME = os.environ.get('CHROME', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')

# Number in the shader; sky, sun, cloud, lit, half-lit, shade, dark, ground, its shadow and accent; and up to four more.
SCENES = {
    'london': (0, '#1c3f94 #ffffff #3f61b0 #ffb8d2 #e58fb4 #6a4a97 #0c1f55 #12296a #0c1f55 #fff4f8', '#ffffff #ffffff #ffffff #ffffff'),
    'rome': (1, '#f08a24 #ffffff #f7ae62 #ffe9c8 #f6c37e #a5431a #12256b #c9601a #12256b #ffe9c8', '#ffffff #ffffff #ffffff #ffffff'),
    'paris': (2, '#5b2fb8 #ffffff #7b55cc #ffd23d #eda42a #8a3a86 #2a1264 #43208f #2a1264 #fff3c4', '#ffffff #ffffff #ffffff #ffffff'),
    'kyoto': (3, '#ffe3a3 #ffffff #fff1cf #e6331f #c42412 #7c1409 #2e0705 #f6c878 #c98a4a #ffffff', '#ffffff #ffffff #ffffff #ffffff'),
    'brighton': (4, '#ffc2d9 #ffffff #ffdfea #fffaf5 #f7dfe0 #5d9c86 #0f6b4f #f39fbf #0f6b4f #ffd23d', '#ffffff #ffffff #ffffff #ffffff'),
    'san-francisco': (5, '#8fdcf0 #ffffff #ffffff #e2461f #c4300c #7a1a08 #4a0f06 #2f8fb8 #1d6f96 #ffffff', '#ffffff #ffffff #ffffff #ffffff'),
    'new-york': (6, '#ffd23d #ffffff #ffe48a #fffaea #f6e3a4 #3f8d6b #0f5a42 #e9ab00 #b98500 #ffffff', '#ffffff #ffffff #ffffff #ffffff'),
    'granada': (7, '#f6b9a3 #ffffff #fbd8ca #e4623a #c94a26 #7c2424 #0b5c63 #2b7f82 #0b5c63 #ffffff', '#ffffff #e59a88 #ffffff #ffffff'),
    'malaga': (8, '#8fdcf0 #ffffff #ffffff #fff3de #f4d5ab #c8643c #8a2f14 #f1cf9a #14607f #ffffff', '#ffffff #ffffff #ffffff #ffffff'),
    'cordoba': (9, '#7d1208 #ffffff #7d1208 #fff0cf #f3cf97 #c98352 #4a0a05 #e0a566 #8a3a1c #ffe3a3', '#ffffff #ffffff #e6331f #8c1a0e'),
    'ronda': (10, '#cfe0a5 #ffffff #e6f0cc #fbeccb #edd09a #a0617c #5c1444 #7fb0a0 #5c1444 #ffffff', '#e7b071 #8a3a5c #ffffff #ffffff'),
    'sevilla': (11, '#f08a24 #ffffff #f7ae62 #ffe9c8 #f6c37e #a5431a #12256b #c9601a #12256b #ffffff', '#ffffff #ffffff #ffb03a #e0731a'),
    'icon': (13, '#1c3f94 #ffffff #1c3f94 #ffc9dd #f39ec0 #8f5aa6 #0e2766 #1c3f94 #132e74 #ffffff', '#ffe6ef #fbbdd4 #ffffff #ffffff'),
}

PAGE = '''<!doctype html><style>*{margin:0}canvas{display:block}</style><canvas id=c width=%d height=%d></canvas><script>
const g=c.getContext('webgl2',{preserveDrawingBuffer:true,antialias:false});const S=(t,s)=>{const x=g.createShader(t);g.shaderSource(x,s);g.compileShader(x);if(!g.getShaderParameter(x,g.COMPILE_STATUS)){document.title='ERR';document.body.append(g.getShaderInfoLog(x));console.log('GLSL '+g.getShaderInfoLog(x))}return x};
const P=g.createProgram();g.attachShader(P,S(g.VERTEX_SHADER,`#version 300 es
in vec2 a;void main(){gl_Position=vec4(a,0,1);}`));g.attachShader(P,S(g.FRAGMENT_SHADER,%s));g.linkProgram(P);g.useProgram(P);
g.bindBuffer(g.ARRAY_BUFFER,g.createBuffer());g.bufferData(g.ARRAY_BUFFER,new Float32Array([-1,-1,3,-1,-1,3]),g.STATIC_DRAW);g.enableVertexAttribArray(0);g.vertexAttribPointer(0,2,g.FLOAT,false,0,0);
g.uniform2f(g.getUniformLocation(P,'R'),c.width,c.height);g.uniform1i(g.getUniformLocation(P,'ST'),%d);g.uniform1i(g.getUniformLocation(P,'AA'),%d);g.uniform3fv(g.getUniformLocation(P,'C'),new Float32Array(%s));g.uniform3fv(g.getUniformLocation(P,'X'),new Float32Array(%s));
g.enable(g.SCISSOR_TEST);const N=64;for(let y=0;y<c.height;y+=N)for(let x=0;x<c.width;x+=N){g.scissor(x,y,N,N);g.drawArrays(g.TRIANGLES,0,3);g.finish()}
</script>'''


def parts(colors): return [int(c[i:i + 2], 16) / 255 for c in colors for i in (1, 3, 5)]


def gray(color):
    r, g, b = parts([color])
    return '#' + '%02x' % round(255 * (.2126 * r + .7152 * g + .0722 * b)) * 3


def draw(name, out, width, height, look='', zoom=1.0):
    number, main, more = SCENES[name]
    main, more = main.split(), more.split()
    if look == 'dark': main[0] = main[2] = main[7] = '#0d1630'; main[8] = '#060b1c'
    if look == 'tinted':
        main, more = [gray(c) for c in main], [gray(c) for c in more]
        main[0] = main[2] = main[7] = main[8] = '#000000'
        main[3:7] = ['#e6e6e6', '#c4c4c4', '#767676', '#3a3a3a']; more[1] = '#d6d6d6'
    wide = '#define WIDE\n' if width > height and number == 0 else ''
    scene = (HERE / 'scene.glsl').read_text().replace('precision highp int;', 'precision highp int;\n%s#define SC %d' % (wide, number), 1)
    if zoom != 1: scene = scene.replace('ta=vec3(.1,.98,0);f=3.5;', 'ta=vec3(.1,.98,0);f=%f;' % (3.5 * zoom))
    with tempfile.TemporaryDirectory() as work:
        page = pathlib.Path(work, 'page.html')
        page.write_text(PAGE % (width, height, json.dumps(scene), 0, 4 if name == 'icon' else 3, json.dumps(parts(main)), json.dumps(parts(more))))
        subprocess.run([CHROME, '--headless', '--no-first-run', '--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--hide-scrollbars',
                        '--user-data-dir=' + work + '/profile', '--window-size=%d,%d' % (width, height), '--virtual-time-budget=4000',
                        '--screenshot=' + str(out), page.as_uri()], check=True, stderr=subprocess.DEVNULL, timeout=120)
    print(out)


for name in sys.argv[1:] or ['launch', *SCENES]:
    if name == 'icon':
        for look in ['', 'dark', 'tinted']: draw('icon', ASSETS / 'AppIcon.appiconset' / ('icon%s.png' % (look and '-' + look)), 1024, 1024, look)
    elif name == 'launch':
        # The same picture half as large again, so the whole shadow fits.
        folder = ASSETS / 'LaunchIcon.imageset'
        draw('icon', folder / 'launch@3x.png', 1536, 1536, zoom=1024 / 1536)
        subprocess.run(['sips', '-Z', '1024', folder / 'launch@3x.png', '--out', folder / 'launch@2x.png'], check=True, stdout=subprocess.DEVNULL)
    else:
        for kind, width, height in [('', 495, 540), ('-wide', 1062, 552)]:
            folder = ASSETS / 'Cities' / ('city-%s%s.imageset' % (name, kind))
            folder.mkdir(parents=True, exist_ok=True)
            file = '%s%s@3x.png' % (name, kind)
            draw(name, folder / file, width, height)
            (folder / 'Contents.json').write_text(json.dumps({'images': [{'filename': file, 'idiom': 'universal', 'scale': '3x'}], 'info': {'author': 'xcode', 'version': 1}}))
