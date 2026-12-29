// What the pages that show a light show share: reading a show out of a link (spec/show-link.md), bringing its
// values into range, and playing it on a row of dots; and, for a community show that comes with a sound
// (spec/community-sound.md), reading and writing the sound's part of a link and the button that plays it.
// Used by show/ (one shared show) and by the gallery of community shows. A show is a stranger's data
// wherever it comes from: every value is checked and brought into range, and text only ever reaches a page
// as text.
(function () {
  "use strict";
  var MAX_TOKEN = 16384, MAX_JSON = 65536, MAX_STEPS = 24, MAX_COLOURS = 6, MAX_NAME = 30;
  var MIN_MS = 300, MAX_MS = 60000, LIGHTS = 6, ABRUPT_MS = 150, ABRUPT_HOLD_MS = 350;
  var APP_LINK = "lightofhuedot://import/";
  // The link the apps make when a show is shared (spec/show-link.md). "Copy link" gives this one wherever the
  // page is read from, because it is the address the apps open by themselves.
  var WEB_LINK = "https://xfreebird.github.io/light-of-huedot/show/#";
  var MAX_SOUND_NAME = 64, MAX_SOUND_BYTES = 5242880, FADE_MS = 250;
  var SOUND_NAME = /^[a-z0-9]+(-[a-z0-9]+)*\.(mp3|m4a)$/, SOUND_SIZE = /^[1-9][0-9]{0,6}$/, SOUND_SUM = /^[0-9a-f]{64}$/;

  function clamp(value, low, high) { return Math.min(Math.max(value, low), high); }
  function finite(value) { return typeof value === "number" && isFinite(value); }
  function isToken(text) { return typeof text === "string" && /^1[A-Za-z0-9_-]{8,}$/.test(text) && text.length <= MAX_TOKEN; }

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

  // A show as a link holds it, {"n": name, "s": [[durationMs, fadeMs, [[h, s, b], …]], …]}, with every value
  // brought into range. Throws when nothing playable is left.
  function clean(data) {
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

  function canDecode() { return typeof DecompressionStream === "function"; }

  async function decode(token) {
    if (!isToken(token)) { throw new Error("not a token"); }
    return clean(JSON.parse(await inflate(bytesOf(token))));
  }

  function seconds(ms) {
    var s = ms / 1000;
    if (s >= 60) {
      var whole = Math.round(s), rest = whole % 60;
      return Math.floor(whole / 60) + " min" + (rest ? " " + rest + " s" : "");
    }
    return (Math.round(s * 100) / 100) + " s";
  }

  // What the app says under a show's name, and whether it carries the notice about flashes: more than one
  // step, and one of them a jump that lasts under a second.
  function describe(show) {
    var count = show.steps.length;
    var loop = show.steps.reduce(function (sum, step) { return sum + step.duration; }, 0);
    return {
      stepsText: count === 1 ? "1 step" : count + " steps",
      loopText: seconds(loop),
      flashing: count > 1 && show.steps.some(function (step) { return step.fade < ABRUPT_MS && step.duration < 1000; })
    };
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
  function mixAll(from, to, t) { return from.map(function (light, i) { return mix(light, to[i], t); }); }

  function paint(dots, lights) {
    lights.forEach(function (light, i) {
      var level = light[3], r = Math.round(light[0] * 255), g = Math.round(light[1] * 255), b = Math.round(light[2] * 255);
      var dot = dots[i];
      if (level <= 0.001) {
        dot.style.background = "";
        dot.style.boxShadow = "none";
      } else {
        var alpha = 0.25 + 0.75 * level;
        dot.style.background = "rgba(" + r + "," + g + "," + b + "," + alpha.toFixed(3) + ")";
        dot.style.boxShadow = "0 0 " + Math.round(10 + 26 * level) + "px rgba(" + r + "," + g + "," + b + "," + (0.6 * level).toFixed(3) + ")";
      }
    });
  }

  // One clock for every preview that is playing.
  var running = [], frame = 0;
  function tick(now) {
    running.forEach(function (player) { player.draw(now); });
    frame = running.length ? requestAnimationFrame(tick) : 0;
  }

  // Puts six dots, one for each of six lights, on a stage and returns what plays the show on them:
  // play(), stop() and playing. Stopped, the dots show the first step.
  function mount(stage, show) {
    var steps = show.steps.map(function (step) {
      // As in the app: a jump is held long enough to stay under three changes a second.
      var abrupt = step.fade < ABRUPT_MS;
      return { fade: step.fade, duration: abrupt ? Math.max(step.duration, ABRUPT_HOLD_MS) : step.duration, lights: lightsOf(step) };
    });
    var loop = steps.reduce(function (sum, step) { return sum + step.duration; }, 0);
    var dots = [], started = 0;
    for (var i = 0; i < LIGHTS; i++) {
      var dot = document.createElement("span");
      dot.className = "dot";
      stage.appendChild(dot);
      dots.push(dot);
    }
    paint(dots, steps[0].lights);

    var player = {
      playing: false,
      draw: function (now) {
        var t = Math.max(now - started, 0) % loop, index = 0;
        while (t >= steps[index].duration) { t -= steps[index].duration; index += 1; }
        var step = steps[index], before = steps[(index + steps.length - 1) % steps.length];
        paint(dots, step.fade > 0 && t < step.fade ? mixAll(before.lights, step.lights, t / step.fade) : step.lights);
      },
      play: function () {
        if (player.playing) { return; }
        player.playing = true;
        started = performance.now();
        running.push(player);
        if (!frame) { frame = requestAnimationFrame(tick); }
      },
      stop: function () {
        if (!player.playing) { return; }
        player.playing = false;
        running.splice(running.indexOf(player), 1);
        paint(dots, steps[0].lights);
      }
    };
    return player;
  }

  // A sound from the three values as a link writes them: the file's name, its size in bytes and its SHA-256.
  // Null when one is missing or not as the contract says; a link like that is a link without a sound.
  function soundFrom(file, size, sum) {
    if (typeof file !== "string" || file.length > MAX_SOUND_NAME || !SOUND_NAME.test(file)) { return null; }
    if (typeof size !== "string" || !SOUND_SIZE.test(size) || Number(size) > MAX_SOUND_BYTES) { return null; }
    if (typeof sum !== "string" || !SOUND_SUM.test(sum)) { return null; }
    return { file: file, size: Number(size), sum: sum };
  }

  // What follows # in the address of a show's page: the token and, after it, the sound when the link names
  // one. Read as tools/show_link.py reads a web link, and tested against spec/community-sound-vectors.json.
  function fragment(text) {
    var found = /^1[A-Za-z0-9_-]{8,}/.exec(text);
    if (!found) { return { token: "", sound: null }; }
    var rest = text.slice(found[0].length), given = {}, twice = false;
    if (rest.charAt(0) !== "&") { return { token: found[0], sound: null }; }
    /^[a-z0-9.=&-]*/.exec(rest.slice(1))[0].replace(/\.+$/, "").split("&").forEach(function (piece) {
      var at = piece.indexOf("="), name = at < 0 ? piece : piece.slice(0, at);
      if (name !== "sound" && name !== "size" && name !== "sum") { return; }
      if (given.hasOwnProperty(name)) { twice = true; }
      given[name] = at < 0 ? "" : piece.slice(at + 1);
    });
    return { token: found[0], sound: twice ? null : soundFrom(given.sound, given.size, given.sum) };
  }

  // The sound of an entry of community/shows.json, with who made it, its licence and where it comes from.
  function listedSound(listed) {
    if (listed === null || typeof listed !== "object" || typeof listed.size !== "number") { return null; }
    var sound = soundFrom(listed.file, String(listed.size), listed.sha256);
    if (!sound) { return null; }
    sound.by = typeof listed.by === "string" ? Array.from(listed.by.replace(/\s+/g, " ").trim()).slice(0, 40).join("") : "";
    sound.licence = ["MIT", "CC0-1.0", "CC-BY-4.0"].indexOf(listed.licence) < 0 ? "" : listed.licence;
    sound.source = typeof listed.source === "string" && /^https:\/\/[^\s"'<>\\]+$/.test(listed.source) ? listed.source : "";
    return sound;
  }

  function parameters(sound) { return "sound=" + sound.file + "&size=" + sound.size + "&sum=" + sound.sum; }
  function size(bytes) {
    return bytes >= 1000000 ? (bytes / 1000000).toFixed(1) + " MB" : Math.max(1, Math.round(bytes / 1000)) + " kB";
  }

  // One sound at a time on a page.
  var heard = null;
  function quiet() { if (heard) { heard.stop(); } }

  // Makes a button play a sound of this site in a loop, and stop it. Nothing is asked of the server before
  // the button is pressed. `name` tells one show's button from another's for someone who cannot see them;
  // `failed` is called when the sound cannot be loaded or played. Returns { playing, stop() }.
  function listen(button, address, name, failed) {
    var audio = null, timer = 0, control = { playing: false, stop: stop };
    function say(text, state) {
      button.textContent = text;
      if (name) { button.setAttribute("aria-label", text + ": " + name); }
      button.classList.toggle("playing", state === "playing");
      button.classList.toggle("loading", state === "loading");
    }
    // Start and stop are faded so that neither clicks. Where a browser does not let a page set the volume,
    // the sound starts and stops at once.
    function fade(from, to, then) {
      var began = performance.now(), fading = audio;
      clearInterval(timer);
      timer = setInterval(function () {
        var part = Math.min((performance.now() - began) / FADE_MS, 1);
        try { fading.volume = from + (to - from) * part; } catch (error) { part = 1; }
        if (part >= 1) { clearInterval(timer); if (then) { then(); } }
      }, 25);
    }
    function drop() {
      clearInterval(timer);
      if (audio) { audio.pause(); audio.removeAttribute("src"); audio.load(); audio = null; }
    }
    function stop() {
      if (!control.playing) { return; }
      control.playing = false;
      if (heard === control) { heard = null; }
      say("Play the sound", "");
      var stopping = audio;
      if (stopping) { fade(stopping.volume, 0, function () { stopping.pause(); try { stopping.currentTime = 0; } catch (error) { /* not loaded yet */ } }); }
    }
    function fail() {
      if (!control.playing) { return; }
      control.playing = false;
      if (heard === control) { heard = null; }
      drop();
      say("Play the sound", "");
      if (failed) { failed(); }
    }
    function begun() {
      if (control.playing && !button.classList.contains("playing")) { say("Stop the sound", "playing"); fade(0, 1); }
    }
    function start() {
      quiet();
      heard = control;
      control.playing = true;
      say("Loading the sound", "loading");
      clearInterval(timer);
      if (!audio) {
        audio = new Audio();
        audio.preload = "auto";
        audio.loop = true;
        audio.addEventListener("error", fail);
        audio.addEventListener("playing", begun);
        audio.src = address;
      }
      try { audio.volume = 0; } catch (error) { /* the volume is the system's */ }
      var playing = audio.play();
      if (playing && playing.then) {
        // A press on Stop before the sound has started ends the wait; that is not a failure.
        playing.then(begun, function (error) { if (!error || error.name !== "AbortError") { fail(); } });
      }
    }
    say("Play the sound", "");
    button.addEventListener("click", function () { if (control.playing) { stop(); } else { start(); } });
    return control;
  }

  window.LightShow = {
    isToken: isToken, canDecode: canDecode, decode: decode, clean: clean, describe: describe, seconds: seconds, mount: mount,
    fragment: fragment, listedSound: listedSound, size: size, listen: listen, quiet: quiet,
    appLink: function (token, sound) { return APP_LINK + token + (sound ? "?" + parameters(sound) : ""); },
    webLink: function (token, sound) { return WEB_LINK + token + (sound ? "&" + parameters(sound) : ""); },
    // What follows # in the address of a show's page on this site.
    pageLink: function (token, sound) { return token + (sound ? "&" + parameters(sound) : ""); }
  };
})();
