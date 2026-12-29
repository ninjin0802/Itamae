// のれんの幕開け。3案の見本で共用する。
// 覆いは JavaScript が作るので、JS が無い・失敗した場合は中身がそのまま読める。
function Noren(opt) {
  'use strict';
  var root = document.documentElement;
  var END = 2.3; // 秒
  var KEY = 'itamae-noren-' + opt.id;
  var box, cv, gl, loc, buf, ibuf, tex, raf = 0, timer = 0, playing = false;
  var W, H, VAL, panels = opt.panels, COLS = Math.ceil(200 / opt.panels), ROWS = 48, pos, idx;
  var still = matchMedia('(prefers-reduced-motion: reduce)');
  var dark = matchMedia('(prefers-color-scheme: dark)');

  function ss(a, b, x) { x = Math.min(1, Math.max(0, (x - a) / (b - a))); return x * x * (3 - 2 * x); }

  function seen() { try { return sessionStorage.getItem(KEY) === '1'; } catch (e) { return false; } }
  function remember() { try { sessionStorage.setItem(KEY, '1'); } catch (e) { /* 保存できなくても続ける */ } }

  function shader(type, src) {
    var s = gl.createShader(type);
    gl.shaderSource(s, src); gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
    return s;
  }

  function init() {
    box = document.createElement('div');
    box.className = 'nr';
    box.setAttribute('aria-hidden', 'true');
    cv = document.createElement('canvas');
    var rod = document.createElement('i');
    box.append(cv, rod);
    box.style.setProperty('--loop', 100 / (panels * 3) + '%');
    gl = cv.getContext('webgl', { premultipliedAlpha: true, antialias: true, preserveDrawingBuffer: true });
    if (!gl) throw new Error('WebGL なし');
    var p = gl.createProgram();
    gl.attachShader(p, shader(gl.VERTEX_SHADER,
      'attribute vec3 p;attribute vec3 n;attribute vec2 t;uniform vec2 size,off;varying vec3 N;varying vec2 T;' +
      'void main(){N=n;T=t;vec2 q=(p.xy+off)/size;gl_Position=vec4(q.x*2.-1.,1.-q.y*2.,-p.z/600.,1.);}'));
    gl.attachShader(p, shader(gl.FRAGMENT_SHADER,
      'precision mediump float;varying vec3 N;varying vec2 T;uniform sampler2D tex;uniform float shade;' +
      'void main(){if(shade>0.){gl_FragColor=vec4(0.,0.,0.,shade);return;}' +
      'vec3 n=normalize(N);vec3 l=normalize(vec3(-.5,.35,.8));float d=max(dot(n,l),0.);' +
      'vec3 c=texture2D(tex,T).rgb*(.34+.82*d)+vec3(.10,.13,.2)*pow(1.-abs(n.z),2.);' +
      'gl_FragColor=vec4(c,1.);}'));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error('link');
    gl.useProgram(p);
    loc = {
      p: gl.getAttribLocation(p, 'p'), n: gl.getAttribLocation(p, 'n'), t: gl.getAttribLocation(p, 't'),
      size: gl.getUniformLocation(p, 'size'), off: gl.getUniformLocation(p, 'off'), shade: gl.getUniformLocation(p, 'shade')
    };
    buf = gl.createBuffer(); ibuf = gl.createBuffer(); tex = gl.createTexture();

    var nv = (COLS + 1) * (ROWS + 1), k = 0;
    pos = new Float32Array(panels * nv * 8);
    idx = new Uint16Array(panels * COLS * ROWS * 6);
    for (var i = 0; i < panels; i++) {
      for (var r = 0; r < ROWS; r++) for (var c = 0; c < COLS; c++) {
        var a = i * nv + r * (COLS + 1) + c, b = a + COLS + 1;
        idx.set([a, a + 1, b, a + 1, b + 1, b], k); k += 6;
      }
    }
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ibuf);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, idx, gl.STATIC_DRAW);
    cv.addEventListener('webglcontextlost', fail);
    document.body.prepend(box);
    root.classList.add('nr-on');
  }

  // 布の染め（地の色、織り目、文字、縫い目）を1枚の絵にする
  function paint() {
    var tw = Math.min(2048, W * 2), th = Math.min(2048, H * 2);
    var c = document.createElement('canvas'); c.width = tw; c.height = th;
    var g = c.getContext('2d');
    var colors = dark.matches ? opt.dark : opt.light;
    g.fillStyle = colors.cloth; g.fillRect(0, 0, tw, th);
    // 染めむら
    var seed = 7;
    function rnd() { seed = (seed * 16807) % 2147483647; return seed / 2147483647; }
    for (var i = 0; i < 2600; i++) {
      g.fillStyle = rnd() < .5 ? 'rgba(255,255,255,.035)' : 'rgba(0,0,0,.05)';
      var x = rnd() * tw;
      g.fillRect(x, rnd() * th, 1 + rnd() * 2, 20 + rnd() * 90);
    }
    for (var y = 0; y < th; y += 4) { g.fillStyle = 'rgba(255,255,255,.035)'; g.fillRect(0, y, tw, 1); }
    g.scale(tw / W, th / H);
    g.fillStyle = g.strokeStyle = colors.ink;
    g.textAlign = 'center'; g.textBaseline = 'middle';
    opt.draw(g, W, H);
    for (var e = 0; e < panels; e++) {
      [[W * e / panels, 1], [W * (e + 1) / panels, -1]].forEach(function (s) {
        g.fillStyle = 'rgba(0,0,0,.28)'; g.fillRect(s[0], H * opt.slit, s[1] * 5, H);
        g.fillStyle = 'rgba(255,255,255,.3)'; g.fillRect(s[0] + s[1] * 7, H * opt.slit, s[1] * 2.5, H);
      });
    }
    g.fillStyle = colors.ink;
    g.globalAlpha = .45; g.lineWidth = 2; g.setLineDash([9, 8]);
    [H * .045, H - 26].forEach(function (yy) { g.beginPath(); g.moveTo(0, yy); g.lineTo(W, yy); g.stroke(); });
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, c);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  }

  function measure(full) {
    W = root.clientWidth; H = innerHeight;
    VAL = W < 640 ? opt.valance * .7 : opt.valance;
    var h = full ? H : Math.ceil(VAL + 30), dpr = Math.min(devicePixelRatio || 1, 2);
    box.style.height = h + 'px';
    box.classList.toggle('nr-full', full);
    cv.width = W * dpr; cv.height = h * dpr;
    cv.style.width = W + 'px'; cv.style.height = h + 'px';
    gl.viewport(0, 0, cv.width, cv.height);
    gl.uniform2f(loc.size, W, h);
  }

  // 時刻 t の布の形。u は横（0〜1、のれん全体）、v は上から下（0〜1）
  function shape(t) {
    var half = W / 2, L = H * 1.015;
    var lift = (L - VAL) * ss(1.12, 1.98, t);
    var done = 1 - ss(2.0, END, t);
    var freq = Math.PI * 2 * Math.max(7, W / 120);
    var nv = (COLS + 1) * (ROWS + 1);
    var mid = (panels - 1) / 2, sets = [];
    for (var j = 0; j < panels; j++) sets.push(rowsAt(Math.abs(j - mid) - .5));
    function rowsAt(rank) {
    var rows = [];
    for (var r = 0; r <= ROWS; r++) {
      var v = r / ROWS;
      // 手の高さ（v=.62）が先に動き、上と裾は少し遅れる
      var tt = t - .28 - .2 * Math.abs(v - .62) - .07 * rank;
      var part = ss(0, .78, tt);
      if (tt > .62) part += .07 * Math.sin((tt - .62) * 12) * Math.exp(-(tt - .62) * 4);
      var tc = t - 1.5 - .16 * v, keep = 1, swing = 0;
      if (tc > 0) {
        keep = Math.exp(-tc * 4.2) * Math.cos(tc * 7.5);
        swing = Math.sin(tc * 9) * Math.exp(-tc * 3.2) * 22 * done;
      }
      var profile = .16 + .82 * ss(0, .66, v) - .16 * ss(.66, 1, v);
      var open = Math.max(-.02, part * keep * done) * profile;
      var gather = Math.max(0, Math.min(1, part * keep * done));
      rows.push({ v: v, open: open, gather: gather, swing: swing, part: part * keep * done });
    }
    return rows;
    }
    for (var i = 0; i < panels; i++) {
      var rank = Math.abs(i - mid) - .5, front = Math.max(0, 2 - rank);
      for (var r = 0; r <= ROWS; r++) {
        var R = sets[i][r], v = R.v;
        var slit = (opt.gap / W) * ss(opt.slit - .015, opt.slit + .015, v);
        var u0 = i / panels + (i ? slit / 2 : 0), u1 = (i + 1) / panels - (i < panels - 1 ? slit / 2 : 0);
        var side = (i + .5) < panels / 2 ? -1 : 1;
        for (var c = 0; c <= COLS; c++) {
          var q = c / COLS, u = u0 + (u1 - u0) * q;
          var d = Math.min(1, Math.abs(u - .5) * 2); // 中央 0、端 1
          var wave = u * freq + Math.sin(u * 23) * .9 + side * v * (1.2 - R.gather * 7.5);
          var breeze = Math.sin(t * 3.1 + u * 9 + v * 2.2) * v;
          var x = half + side * half * (R.open + Math.pow(d, 1 + .25 * R.gather) * (1 - R.open));
          // 寄った布ほど深いひだになる。切れ目のそばは布の端がめくれる
          var amp = 5 + 9 * v + R.gather * (20 + 26 * v);
          var z = amp * Math.sin(wave) + R.gather * 14 * Math.sin(wave * 2.3 + v * 9) * v + breeze * 10
            + Math.sin(q * Math.PI) * 9 * v
            + R.gather * front * 22;
          x += breeze * 7 + R.swing * v + R.gather * Math.cos(wave) * 7 * v * (1 - d * d)
            + Math.sin(t * 2.4 + i * 1.7) * 3 * v * v * done;
          // 下のほうは中の布が遅れて残り、外の布との間に切れ目が開く
          if (rank < 1) x -= side * R.gather * 58 * Math.pow(v, 3) * Math.min(1, W / 900);
          var y = v * L - lift + v * v * Math.sin(q * Math.PI) * opt.hem
            - Math.max(0, R.part) * L * .14 * Math.pow(1 - d, 2) * v * v
            + R.gather * 9 * v * Math.sin(wave + 1.3)
            - R.gather * rank * 48 * v * v;
          var o = (i * nv + r * (COLS + 1) + c) * 8;
          pos[o] = x; pos[o + 1] = y; pos[o + 2] = z; pos[o + 6] = u; pos[o + 7] = v;
        }
      }
      // 法線
      for (r = 0; r <= ROWS; r++) for (c = 0; c <= COLS; c++) {
        var at = function (rr, cc) { return (i * nv + rr * (COLS + 1) + cc) * 8; };
        var a = at(r, Math.max(0, c - 1)), b = at(r, Math.min(COLS, c + 1));
        var e = at(Math.max(0, r - 1), c), f = at(Math.min(ROWS, r + 1), c);
        var ax = pos[b] - pos[a], ay = pos[b + 1] - pos[a + 1], az = pos[b + 2] - pos[a + 2];
        var bx = pos[f] - pos[e], by = pos[f + 1] - pos[e + 1], bz = pos[f + 2] - pos[e + 2];
        // 画面の下向きが +y なので、手前を向く法線は a×b
        var nx = ay * bz - az * by, ny = az * bx - ax * bz, nz = ax * by - ay * bx;
        var len = Math.hypot(nx, ny, nz) || 1, k = at(r, c);
        pos[k + 3] = nx / len; pos[k + 4] = -ny / len; pos[k + 5] = Math.abs(nz) / len;
      }
    }
  }

  function render(t) {
    shape(t);
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, pos, gl.DYNAMIC_DRAW);
    [[loc.p, 3, 0], [loc.n, 3, 12], [loc.t, 2, 24]].forEach(function (a) {
      gl.enableVertexAttribArray(a[0]);
      gl.vertexAttribPointer(a[0], a[1], gl.FLOAT, false, 32, a[2]);
    });
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    // 奥のページに落ちる影（ずらして薄く重ね、ふちをぼかす）
    gl.disable(gl.DEPTH_TEST);
    gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    for (var s = 1; s <= 5; s++) {
      gl.uniform2f(loc.off, 0, s * (t < END ? 7 : 2.4));
      gl.uniform1f(loc.shade, .065);
      gl.drawElements(gl.TRIANGLES, idx.length, gl.UNSIGNED_SHORT, 0);
    }
    gl.disable(gl.BLEND); gl.enable(gl.DEPTH_TEST);
    gl.uniform2f(loc.off, 0, 0);
    gl.uniform1f(loc.shade, 0);
    gl.drawElements(gl.TRIANGLES, idx.length, gl.UNSIGNED_SHORT, 0);
  }

  var skipEvents = ['pointerdown', 'wheel', 'touchmove', 'keydown', 'scroll', 'resize'];

  function stop() {
    cancelAnimationFrame(raf); clearTimeout(timer); raf = 0; playing = false;
    skipEvents.forEach(function (e) { removeEventListener(e, settle); });
    root.classList.remove('nr-playing');
  }

  // 上の端に残った形で止める
  function settle() {
    try { stop(); measure(false); paint(); render(END); } catch (e) { fail(e); }
  }

  function fail(e) {
    stop();
    if (box) box.remove();
    root.classList.remove('nr-on');
    if (e && e.message) console.warn('のれんを表示できません: ' + e.message);
  }

  function play(at) {
    try {
      stop(); measure(true); paint();
      playing = true; root.classList.add('nr-playing');
      remember();
      if (at !== undefined) { render(at); return; } // 見本の確認用: ?t=0.8 でその時刻の形を止めて見る
      render(0);
      var start = 0;
      timer = setTimeout(settle, 4000); // 描画が止まっても覆いを残さない
      setTimeout(function () {
        if (playing) skipEvents.forEach(function (e) { addEventListener(e, settle, { passive: true }); });
      }, 60);
      raf = requestAnimationFrame(function frame(now) {
        try {
          start = start || now;
          var t = (now - start) / 1000;
          if (t >= END) return settle();
          render(t);
          raf = requestAnimationFrame(frame);
        } catch (e) { fail(e); }
      });
    } catch (e) { fail(e); }
  }

  try {
    init();
    var m = /[?&]t=([\d.]+)/.exec(location.search);
    if (m) play(+m[1]);
    else if (still.matches || seen() || location.hash) settle();
    else play();
    addEventListener('resize', function () { if (!playing && box.isConnected) settle(); });
    dark.addEventListener('change', function () { if (!playing && box.isConnected) settle(); });
    document.addEventListener('DOMContentLoaded', function () {
      // ページの高さが決まり、スクロールバーが出た後の幅に合わせる
      if (!playing && box.isConnected && root.clientWidth !== W) settle();
      var again = document.getElementById('again');
      if (!again || !box.isConnected || still.matches) return;
      again.hidden = false;
      again.addEventListener('click', function () { scrollTo(0, 0); play(); });
    });
  } catch (e) { fail(e); }
}
