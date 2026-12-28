// The app's mark in motion: a glowing sphere, a ring around it and four small spheres that ride the ring.
// It is the scene of the app icon (tools/platform_icons.swift) moving as spec/intro.md describes, drawn on
// a canvas. Nothing is loaded from elsewhere.
//
//   <div data-intro>            plays the intro once, then the small spheres keep drifting round the ring
//   <div data-intro="once">     plays the intro and comes to rest
//
// The element keeps whatever it holds (a still picture, say) when scripts are off or when the visitor asked
// the system for less motion. `?intro-at=1.2` in the address freezes the picture at that many seconds, for
// checking it against the other apps.
(function () {
  "use strict";

  // The scene, in units of the stage's height from its middle, y upwards (spec/intro.md, section 1).
  var SPHERE = 0.212, ACROSS = 0.405, ALONG = 0.128, ROLL = -16 * Math.PI / 180, DEPTH = 0.30, SCALE = 0.86;
  var ORBS = [
    { rest: 300, radius: 0.040, rgb: [41, 121, 255] },   // blue
    { rest: 212, radius: 0.035, rgb: [255, 45, 85] },    // red
    { rest: 38, radius: 0.036, rgb: [140, 92, 255] },    // violet
    { rest: 148, radius: 0.034, rgb: [0, 230, 150] }     // green
  ];

  // The motion (spec/intro.md, section 2). Times in seconds.
  var LENGTH = 2.2;
  function clamp(u) { return u < 0 ? 0 : u > 1 ? 1 : u; }
  function smooth(u) { u = clamp(u); return u * u * (3 - 2 * u); }
  function easeOutCubic(u) { u = clamp(u); return 1 - Math.pow(1 - u, 3); }
  function easeOutBack(u) { u = clamp(u); var c1 = 1.70158, c3 = c1 + 1; return 1 + c3 * Math.pow(u - 1, 3) + c1 * Math.pow(u - 1, 2); }
  function sphereScale(t) { return 0.55 + 0.45 * easeOutBack(t / 0.60); }
  function sphereOpacity(t) { return clamp(t / 0.25); }
  function glowAmount(t) { return smooth((t - 0.10) / 0.70); }
  function ringOpacity(t) { return smooth((t - 0.30) / 0.50); }
  function orbStart(i) { return 0.25 + 0.09 * i; }
  function orbAngle(i, t) { return ORBS[i].rest - (1 - easeOutCubic((t - orbStart(i)) / (1.70 - orbStart(i)))) * (420 + 30 * i); }
  function orbOpacity(i, t) { return clamp((t - orbStart(i)) / 0.25); }
  // After the intro, on this page only: the small spheres drift on, picking up speed gently.
  function drift(t) { var s = Math.max(0, t - LENGTH); return 7.5 * s * s / (s + 1.5); }

  function rgba(rgb, a) { return "rgba(" + rgb[0] + "," + rgb[1] + "," + rgb[2] + "," + a + ")"; }
  function mix(rgb, towards, amount) { return rgb.map(function (v) { return Math.round(v + (towards - v) * amount); }); }

  function onRing(degrees) {
    var a = degrees * Math.PI / 180, x = ACROSS * Math.cos(a), y = ALONG * Math.sin(a);
    return { x: x * Math.cos(ROLL) - y * Math.sin(ROLL), y: x * Math.sin(ROLL) + y * Math.cos(ROLL), near: -Math.sin(a) };
  }

  function glow(ctx, x, y, radius, stops) {
    var g = ctx.createRadialGradient(x, y, 0, x, y, radius);
    stops.forEach(function (s) { g.addColorStop(s[0], s[1]); });
    ctx.save();
    ctx.globalCompositeOperation = "lighter";
    ctx.fillStyle = g;
    ctx.fillRect(x - radius, y - radius, radius * 2, radius * 2);
    ctx.restore();
  }

  // A lit ball: bright where the light falls (upper left), darker towards the far edge, a soft shine and a
  // thin lighter edge on the side away from the light.
  function ball(ctx, x, y, r, stops, shine, edge) {
    ctx.save();
    ctx.beginPath(); ctx.arc(x, y, r, 0, Math.PI * 2); ctx.clip();
    var g = ctx.createRadialGradient(x - r * 0.34, y - r * 0.38, 0, x, y, r);
    stops.forEach(function (s) { g.addColorStop(s[0], s[1]); });
    ctx.fillStyle = g; ctx.fillRect(x - r, y - r, r * 2, r * 2);
    var px = x - r * 0.20, py = y - r * 0.22;
    g = ctx.createRadialGradient(px, py, 0, px, py, r * 1.26);
    g.addColorStop(0, rgba(edge.rgb, 0)); g.addColorStop(0.86, rgba(edge.rgb, 0)); g.addColorStop(1, rgba(edge.rgb, edge.a));
    ctx.fillStyle = g; ctx.fillRect(x - r, y - r, r * 2, r * 2);
    ctx.translate(x - r * 0.36, y - r * 0.44); ctx.rotate(-40 * Math.PI / 180); ctx.scale(1, 0.62);
    g = ctx.createRadialGradient(0, 0, 0, 0, 0, r * 0.42);
    g.addColorStop(0, "rgba(255,255,255," + shine + ")"); g.addColorStop(0.45, "rgba(255,255,255," + shine * 0.35 + ")"); g.addColorStop(1, "rgba(255,255,255,0)");
    ctx.fillStyle = g; ctx.fillRect(-r, -r, r * 2, r * 2);
    ctx.restore();
  }

  // One half of the ring, thicker and brighter where it is nearer.
  function ring(ctx, cx, cy, unit, near, opacity) {
    if (opacity <= 0) { return; }
    var across = ACROSS * unit, along = ALONG * unit, steps = 120, outer = [], inner = [], i;
    for (i = 0; i <= steps; i++) {
      var a = (near ? Math.PI : 0) + Math.PI * i / steps;
      var x = across * Math.cos(a), y = along * Math.sin(a);
      var nx = along * Math.cos(a), ny = across * Math.sin(a), len = Math.max(Math.hypot(nx, ny), 0.0001);
      var half = unit * (0.0040 + 0.0062 * (1 - Math.sin(a)) / 2) / 2;
      outer.push([x + nx / len * half, y + ny / len * half]);
      inner.push([x - nx / len * half, y - ny / len * half]);
    }
    ctx.save();
    ctx.translate(cx, cy); ctx.rotate(-ROLL); ctx.scale(1, -1);      // to the ring's own frame, y upwards
    ctx.beginPath();
    outer.concat(inner.reverse()).forEach(function (p, k) { if (k) { ctx.lineTo(p[0], p[1]); } else { ctx.moveTo(p[0], p[1]); } });
    ctx.closePath();
    var g = ctx.createLinearGradient(0, along, 0, -along);
    g.addColorStop(0, "rgba(200,206,255," + 0.16 * opacity + ")"); g.addColorStop(1, "rgba(206,212,255," + 0.74 * opacity + ")");
    ctx.fillStyle = g; ctx.fill();
    ctx.restore();
  }

  function orb(ctx, cx, cy, unit, item, degrees, opacity) {
    if (opacity <= 0) { return; }
    var p = onRing(degrees), x = cx + p.x * unit, y = cy - p.y * unit, r = item.radius * unit * (1 + DEPTH * p.near), far = p.near < 0;
    ctx.save();
    ctx.globalAlpha = opacity;
    glow(ctx, x, y, r * 3.6, [[0, rgba(item.rgb, far ? 0.34 : 0.50)], [0.4, rgba(item.rgb, far ? 0.12 : 0.18)], [1, rgba(item.rgb, 0)]]);
    ball(ctx, x, y, r, [[0, rgba(mix(item.rgb, 255, 0.72), 1)], [0.34, rgba(item.rgb, 1)], [1, rgba(mix(item.rgb, 0, 0.58), 1)]], 0.85, { rgb: [210, 214, 255], a: 0.35 });
    ctx.restore();
  }

  // The whole scene at `t` seconds. `rest` draws it as it stands when the intro is over.
  function draw(ctx, side, t, loops) {
    var cx = side / 2, cy = side / 2, unit = side * SCALE;
    ctx.clearRect(0, 0, side, side);
    ctx.fillStyle = "rgb(8,9,18)"; ctx.fillRect(0, 0, side, side);
    var g = ctx.createRadialGradient(cx, cy, 0, cx, cy, side * 0.78);
    g.addColorStop(0, "rgb(34,36,84)"); g.addColorStop(0.5, "rgb(17,19,42)"); g.addColorStop(1, "rgb(8,9,18)");
    ctx.fillStyle = g; ctx.fillRect(0, 0, side, side);

    var breath = t > LENGTH ? 1 + 0.06 * Math.sin(2 * Math.PI * (t - LENGTH) / 2.4) : 1;
    var amount = glowAmount(t) * breath;
    glow(ctx, cx, cy, unit * 0.47, [[0, "rgba(255,168,60," + 0.66 * amount + ")"], [0.46, "rgba(255,150,48," + 0.42 * amount + ")"],
                                    [0.72, "rgba(255,128,40," + 0.10 * amount + ")"], [1, "rgba(255,120,30,0)"]]);
    var placed = ORBS.map(function (item, i) {
      var degrees = orbAngle(i, t) + (loops ? drift(t) : 0);
      return { item: item, degrees: degrees, near: onRing(degrees).near, opacity: orbOpacity(i, t) };
    }).sort(function (a, b) { return a.near - b.near; });

    ring(ctx, cx, cy, unit, false, ringOpacity(t));
    placed.filter(function (o) { return o.near < 0; }).forEach(function (o) { orb(ctx, cx, cy, unit, o.item, o.degrees, o.opacity); });
    ctx.save();
    ctx.globalAlpha = sphereOpacity(t);
    ball(ctx, cx, cy, SPHERE * unit * sphereScale(t),
         [[0, "rgb(255,253,240)"], [0.16, "rgb(255,240,178)"], [0.46, "rgb(255,200,84)"], [0.76, "rgb(250,148,40)"], [0.93, "rgb(214,100,24)"], [1, "rgb(160,66,18)"]],
         1, { rgb: [255, 214, 170], a: 0.34 });
    ctx.restore();
    ring(ctx, cx, cy, unit, true, ringOpacity(t));
    placed.filter(function (o) { return o.near >= 0; }).forEach(function (o) { orb(ctx, cx, cy, unit, o.item, o.degrees, o.opacity); });
  }

  function mount(element) {
    var calm = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    var frozen = new URLSearchParams(window.location.search).get("intro-at");
    if (calm && frozen === null) { return; }                       // the still picture stays
    var canvas = document.createElement("canvas"), ctx = canvas.getContext("2d");
    if (!ctx) { return; }
    var loops = element.getAttribute("data-intro") !== "once";
    canvas.setAttribute("role", "img");
    canvas.setAttribute("aria-label", element.getAttribute("data-intro-label") || "The Light of Huedot mark: a glowing sphere with four small coloured spheres circling it.");
    // Its size and rounded corners are in intro.css: the page's policy allows no styles set from here.
    var side = 0;
    function fit() {
      var css = Math.min(element.clientWidth, element.clientHeight) || element.clientWidth;
      var next = Math.round(css * Math.min(window.devicePixelRatio || 1, 2));
      if (next && next !== side) { side = next; canvas.width = canvas.height = side; }
    }
    while (element.firstChild) { element.removeChild(element.firstChild); }
    element.appendChild(canvas);
    fit();

    if (frozen !== null) { draw(ctx, side, parseFloat(frozen) || 0, loops); return; }
    var started = null, visible = true, frame = null;
    function step(now) {
      frame = null;
      if (started === null) { started = now; }
      var t = (now - started) / 1000;
      fit();
      draw(ctx, side, t, loops);
      if (visible && !document.hidden && (loops || t < LENGTH + 0.1)) { frame = window.requestAnimationFrame(step); }
    }
    function wake() { if (frame === null) { frame = window.requestAnimationFrame(step); } }
    if ("IntersectionObserver" in window) {
      new IntersectionObserver(function (entries) { visible = entries[0].isIntersecting; if (visible) { wake(); } }).observe(element);
    }
    document.addEventListener("visibilitychange", function () { if (!document.hidden) { wake(); } });
    window.addEventListener("resize", wake);
    wake();
  }

  function start() { Array.prototype.forEach.call(document.querySelectorAll("[data-intro]"), mount); }
  if (document.readyState === "loading") { document.addEventListener("DOMContentLoaded", start); } else { start(); }
})();
