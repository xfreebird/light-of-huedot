// Reads the show in this page's link (spec/show-link.md) and draws it. The link is a stranger's data:
// every value is checked and brought into range, and text only ever reaches the page as text.
(function () {
  "use strict";
  var MAX_TOKEN = 16384, MAX_JSON = 65536, MAX_STEPS = 24, MAX_COLOURS = 6, MAX_NAME = 30;
  var MIN_MS = 300, MAX_MS = 60000, LIGHTS = 6, ABRUPT_MS = 150, ABRUPT_HOLD_MS = 350;

  function clamp(value, low, high) { return Math.min(Math.max(value, low), high); }
  function finite(value) { return typeof value === "number" && isFinite(value); }

  function bytesOf(token) {
    var body = token.slice(1).replace(/-/g, "+").replace(/_/g, "/");
    while (body.length % 4) { body += "="; }
    var text = atob(body), bytes = new Uint8Array(text.length);
    for (var i = 0; i < text.length; i++) { bytes[i] = text.charCodeAt(i); }
    return bytes;
  }

  // Inflates raw DEFLATE and gives up as soon as the output passes the limit.
  async function inflate(bytes) {
    var stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
    var reader = stream.getReader(), parts = [], total = 0;
    for (;;) {
      var read = await reader.read();
      if (read.done) { break; }
      total += read.value.length;
      if (total > MAX_JSON) { await reader.cancel(); throw new Error("too large"); }
      parts.push(read.value);
    }
    var all = new Uint8Array(total), at = 0;
    parts.forEach(function (part) { all.set(part, at); at += part.length; });
    return new TextDecoder("utf-8", { fatal: true }).decode(all);
  }

  async function decode(token) {
    if (!/^1[A-Za-z0-9_-]{8,}$/.test(token) || token.length > MAX_TOKEN) { throw new Error("not a token"); }
    var data = JSON.parse(await inflate(bytesOf(token)));
    if (data === null || typeof data !== "object" || Array.isArray(data) || !Array.isArray(data.s)) { throw new Error("not a show"); }
    var name = typeof data.n === "string" ? Array.from(data.n.trim()).slice(0, MAX_NAME).join("") : "";
    var steps = [];
    data.s.slice(0, MAX_STEPS).forEach(function (item) {
      if (!Array.isArray(item) || item.length < 3 || !finite(item[0]) || !finite(item[1]) || !Array.isArray(item[2])) { return; }
      var duration = clamp(item[0], MIN_MS, MAX_MS), colours = [];
      item[2].forEach(function (colour) {
        if (colours.length < MAX_COLOURS && Array.isArray(colour) && colour.length >= 3 && colour.slice(0, 3).every(finite)) {
          colours.push({ h: clamp(colour[0], 0, 1), s: clamp(colour[1], 0, 1), b: clamp(colour[2], 0, 1) });
        }
      });
      if (colours.length) { steps.push({ duration: duration, fade: clamp(item[1], 0, duration), colours: colours }); }
    });
    if (!steps.length) { throw new Error("no steps"); }
    return { name: name, steps: steps };
  }

  // The colour at full strength; how bright the light is comes from b, as in the app.
  function rgbOf(colour) {
    var h = (colour.h % 1) * 6, sector = Math.floor(h), f = h - sector, s = colour.s;
    var p = 1 - s, q = 1 - s * f, t = 1 - s * (1 - f);
    var rgb = [[1, t, p], [q, 1, p], [p, 1, t], [p, q, 1], [t, p, 1], [1, p, q]][sector % 6];
    return [rgb[0], rgb[1], rgb[2], colour.b];
  }
  function lightsOf(step) {
    var lights = [];
    for (var i = 0; i < LIGHTS; i++) { lights.push(rgbOf(step.colours[i % step.colours.length])); }
    return lights;
  }
  function mix(a, b, t) { return a.map(function (value, i) { return value + (b[i] - value) * t; }); }

  function paint(dots, lights) {
    lights.forEach(function (light, i) {
      var level = light[3], r = Math.round(light[0] * 255), g = Math.round(light[1] * 255), b = Math.round(light[2] * 255);
      var dot = dots[i];
      if (level <= 0.001) {
        dot.style.background = "#1d2036";
        dot.style.boxShadow = "none";
      } else {
        var alpha = 0.25 + 0.75 * level;
        dot.style.background = "rgba(" + r + "," + g + "," + b + "," + alpha.toFixed(3) + ")";
        dot.style.boxShadow = "0 0 " + Math.round(10 + 26 * level) + "px rgba(" + r + "," + g + "," + b + "," + (0.6 * level).toFixed(3) + ")";
      }
    });
  }

  function seconds(ms) {
    var s = ms / 1000;
    if (s >= 60) {
      var whole = Math.round(s), rest = whole % 60;
      return Math.floor(whole / 60) + " min" + (rest ? " " + rest + " s" : "");
    }
    return (Math.round(s * 100) / 100) + " s";
  }

  function show(found, token) {
    var steps = found.steps.map(function (step) {
      // As in the app: a jump is held long enough to stay under three changes a second.
      var abrupt = step.fade < ABRUPT_MS;
      return { fade: step.fade, duration: abrupt ? Math.max(step.duration, ABRUPT_HOLD_MS) : step.duration, lights: lightsOf(step), abrupt: abrupt };
    });
    var loop = steps.reduce(function (sum, step) { return sum + step.duration; }, 0);
    var stored = found.steps.reduce(function (sum, step) { return sum + step.duration; }, 0);   // what the app shows
    var title = found.name || "A light show";
    document.getElementById("name").textContent = title;
    document.title = title + ", a light show for Light of Huedot";
    document.getElementById("summary").textContent =
      (steps.length === 1 ? "1 step" : steps.length + " steps") + ", a loop of " + seconds(stored) + ". Shared from Light of Huedot.";
    document.getElementById("open").setAttribute("href", "lightofhuedot://import/" + token);
    document.getElementById("flash").hidden = !(steps.length > 1 && steps.some(function (step) { return step.abrupt && step.duration < 1000; }));

    var stage = document.getElementById("stage"), dots = [];
    for (var i = 0; i < LIGHTS; i++) {
      var dot = document.createElement("span");
      dot.className = "dot";
      stage.appendChild(dot);
      dots.push(dot);
    }
    paint(dots, steps[0].lights);

    var playing = false, started = 0, frame = 0, button = document.getElementById("toggle");
    function draw(now) {
      var t = (now - started) % loop, index = 0;
      while (t >= steps[index].duration) { t -= steps[index].duration; index += 1; }
      var step = steps[index], before = steps[(index + steps.length - 1) % steps.length];
      paint(dots, step.fade > 0 && t < step.fade ? mix2(before.lights, step.lights, t / step.fade) : step.lights);
      if (playing) { frame = requestAnimationFrame(draw); }
    }
    function mix2(from, to, t) { return from.map(function (light, i) { return mix(light, to[i], t); }); }
    button.addEventListener("click", function () {
      playing = !playing;
      button.textContent = playing ? "Stop the preview" : "Play the preview";
      button.setAttribute("aria-pressed", playing ? "true" : "false");
      cancelAnimationFrame(frame);
      if (playing) { started = performance.now(); frame = requestAnimationFrame(draw); } else { paint(dots, steps[0].lights); }
    });
    document.getElementById("found").hidden = false;
  }

  function start() {
    var token = location.hash.replace(/^#/, "");
    document.getElementById("found").hidden = true;
    document.getElementById("missing").hidden = true;
    document.getElementById("stage").textContent = "";
    if (typeof DecompressionStream !== "function") { document.getElementById("missing").hidden = false; return; }
    decode(token).then(function (found) { show(found, token); }, function () { document.getElementById("missing").hidden = false; });
  }
  window.addEventListener("hashchange", function () { location.reload(); });
  start();
})();
