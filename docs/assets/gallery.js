// The gallery of community shows. It reads this site's own list, community/shows.json (written by
// tools/community.py from the files in community/shows/), and makes a card for each show: a preview on six
// dots, the name, who it is by, and a button that hands the show to the app. A show that comes with a sound
// (spec/community-sound.md) says so on its card, with whose sound it is and under which licence, and has a
// button to hear it; its links carry the sound's name, size and SHA-256 on to the app.
//
// A place for the cards is an element with data-gallery="<where shows.json is>". It also says where the page
// of one show, the downloads page and the sounds are (data-show-page, data-downloads, data-sounds), and may
// ask for only the first few shows that do not change abruptly (data-first="3"). A button with
// data-gallery-previews stops and starts the previews, and an element with data-gallery-count is told how
// many shows there are.
//
// Previews play by themselves while they are on screen, except where the system asks for less motion and
// except for shows that change abruptly: those wait for their own button. A sound never plays by itself, and
// its file is not asked for until its button is pressed. One sound plays at a time; the button that stops a
// card's preview stops its sound too, and so does the button that stops all previews.
(function () {
  "use strict";
  var core = window.LightShow;
  var lessMotion = window.matchMedia ? window.matchMedia("(prefers-reduced-motion: reduce)").matches : false;
  var auto = !lessMotion, cards = [], switches = [];
  var REPOSITORY = "https://github.com/xfreebird/light-of-huedot";
  var LICENCES = {
    "MIT": ["MIT licence", REPOSITORY + "/blob/main/LICENSE"],
    "CC0-1.0": ["CC0 1.0", "https://creativecommons.org/publicdomain/zero/1.0/"],
    "CC-BY-4.0": ["CC BY 4.0", "https://creativecommons.org/licenses/by/4.0/"]
  };

  function make(tag, className, text) {
    var element = document.createElement(tag);
    if (className) { element.className = className; }
    if (text !== undefined) { element.textContent = text; }
    return element;
  }
  function line(value, most) {
    return typeof value === "string" ? Array.from(value.replace(/\s+/g, " ").trim()).slice(0, most).join("") : "";
  }

  function wanted(card) {
    if (!card.onScreen) { return false; }
    if (card.asked !== null) { return card.asked; }
    return auto && !card.flashing;
  }
  function settle(card) {
    var play = wanted(card);
    if (play && !card.player.playing) { card.player.play(); }
    if (!play && card.player.playing) { card.player.stop(); }
    card.button.textContent = play ? "Stop" : "Preview";
    card.button.setAttribute("aria-label", (play ? "Stop: " : "Preview: ") + card.name);
    card.button.classList.toggle("playing", play);
  }
  function settleAll() {
    cards.forEach(settle);
    switches.forEach(function (button) { button.textContent = auto ? "Stop the previews" : "Play the previews"; });
  }

  // On screen means any part of the preview is: its button lies on it, so a button that can be pressed
  // always belongs to a preview that may play.
  var watcher = typeof IntersectionObserver === "function" ? new IntersectionObserver(function (entries) {
    entries.forEach(function (entry) {
      cards.forEach(function (card) {
        if (card.stage === entry.target) { card.onScreen = entry.isIntersecting; settle(card); }
      });
    });
  }) : null;

  function copy(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) { return navigator.clipboard.writeText(text); }
    return new Promise(function (done, failed) {
      var field = make("textarea");
      field.value = text;
      field.setAttribute("readonly", "");
      field.className = "visually-hidden";
      document.body.appendChild(field);
      field.select();
      var copied = false;
      try { copied = document.execCommand("copy"); } catch (error) { copied = false; }
      document.body.removeChild(field);
      if (copied) { done(); } else { failed(); }
    });
  }

  function cardFor(entry, place) {
    var show = core.clean({ n: entry.name, s: entry.steps });
    if (!show.name || !core.isToken(entry.token)) { throw new Error("not listed"); }
    var about = core.describe(show), by = line(entry.by, 40), words = line(entry.about, 140);
    var sound = core.listedSound(entry.sound);
    var showPage = (place.getAttribute("data-show-page") || "../show/") + "#" + core.pageLink(entry.token, sound);

    var item = make("li", "show-card");
    if (typeof entry.id === "string" && /^[a-z0-9]+(-[a-z0-9]+)*$/.test(entry.id)) { item.id = entry.id; }

    var frame = make("div", "stage-frame"), stage = make("div", "stage");
    stage.setAttribute("role", "img");
    stage.setAttribute("aria-label", "A preview of " + show.name + ": six dots stand for six lights.");
    var button = make("button", "stage-button", "Preview");
    button.type = "button";
    frame.appendChild(stage);
    frame.appendChild(button);
    item.appendChild(frame);

    var body = make("div", "show-card-body");
    body.appendChild(make("h3", "", show.name));
    if (by) { body.appendChild(make("p", "show-by", "by " + by)); }
    if (words) { body.appendChild(make("p", "show-about", words)); }
    body.appendChild(make("p", "show-meta", about.stepsText + " · " + about.loopText + " loop"));
    if (about.flashing) {
      body.appendChild(make("p", "show-flash", "Changes colour abruptly. Skip the preview and the show if flashing lights affect you or anyone in the room."));
    }

    var status = make("p", "show-status");
    status.setAttribute("role", "status");
    status.hidden = true;
    function say(text, linkText, linkTo) {
      status.textContent = text;
      if (linkText) {
        var link = make("a", "", linkText);
        link.href = linkTo;
        status.appendChild(link);
        status.appendChild(document.createTextNode("."));
      }
      status.hidden = false;
    }

    var listening = null;
    if (sound) {
      var row = make("div", "show-sound"), listen = make("button", "sound-button");
      listen.type = "button";
      var credit = make("p", "", "Sound" + (sound.by ? " by " + sound.by : "") + " · ");
      if (LICENCES[sound.licence]) {
        var licence = make("a", "", LICENCES[sound.licence][0]);
        licence.href = LICENCES[sound.licence][1];
        credit.appendChild(licence);
        credit.appendChild(document.createTextNode(" · "));
      }
      if (sound.source) {
        var source = make("a", "", "source");
        source.href = sound.source;
        source.rel = "noopener noreferrer";
        source.setAttribute("aria-label", "Where the sound of " + show.name + " comes from");
        credit.appendChild(source);
        credit.appendChild(document.createTextNode(" · "));
      }
      credit.appendChild(document.createTextNode(core.size(sound.size)));
      row.appendChild(listen);
      row.appendChild(credit);
      body.appendChild(row);
      listening = core.listen(listen, (place.getAttribute("data-sounds") || "sounds/") + sound.file, show.name, function () {
        say("The sound could not be played here. The show can still be added, with its sound.");
      });
    }

    var actions = make("div", "show-actions");
    var add = make("a", "button primary small", "Add to the app");
    add.href = core.appLink(entry.token, sound);
    add.setAttribute("aria-label", "Add to the app: " + show.name);
    add.addEventListener("click", function () {
      say("The app asks before it adds the show" + (sound ? ", with its sound or without" : "") +
        ". If nothing opened, the app is not on this device: ",
        "see where to get it", place.getAttribute("data-downloads") || "../downloads/");
    });
    actions.appendChild(add);
    body.appendChild(actions);

    var links = make("p", "show-links");
    var page = make("a", "", "Open its page");
    page.href = showPage;
    page.setAttribute("aria-label", "Open its page: " + show.name);
    var copier = make("button", "link-button", "Copy link");
    copier.type = "button";
    copier.setAttribute("aria-label", "Copy link: " + show.name);
    copier.addEventListener("click", function () {
      copy(core.webLink(entry.token, sound)).then(
        function () { say("The link is on the clipboard."); },
        function () { say("The link could not be copied here. Open the show's page and copy its address."); });
    });
    links.appendChild(page);
    links.appendChild(copier);
    body.appendChild(links);
    body.appendChild(status);
    item.appendChild(body);

    var card = { name: show.name, stage: stage, button: button, player: core.mount(stage, show), flashing: about.flashing, onScreen: !watcher, asked: null };
    button.addEventListener("click", function () {
      card.asked = !card.player.playing;
      if (!card.asked && listening) { listening.stop(); }
      settle(card);
    });
    cards.push(card);
    return { item: item, card: card };
  }

  function fill(place, data) {
    var entries = data && Array.isArray(data.shows) ? data.shows : [];
    var first = parseInt(place.getAttribute("data-first") || "", 10), made = [];
    entries.forEach(function (entry) {
      if (first && made.length >= first) { return; }
      try {
        var built = cardFor(entry, place);
        if (first && built.card.flashing) { cards.pop(); return; }
        made.push(built);
      } catch (error) { /* An entry that cannot be read is left out. */ }
    });
    place.textContent = "";
    if (!made.length) { place.appendChild(make("li", "gallery-empty", "No shows are listed yet.")); return 0; }
    made.forEach(function (built) {
      place.appendChild(built.item);
      if (watcher) { watcher.observe(built.card.stage); }
      settle(built.card);
    });
    return made.length;
  }

  function start() {
    Array.prototype.forEach.call(document.querySelectorAll("[data-gallery-previews]"), function (button) {
      switches.push(button);
      button.hidden = false;
      button.addEventListener("click", function () {
        auto = !auto;
        if (!auto) { core.quiet(); }
        cards.forEach(function (card) { card.asked = null; });
        settleAll();
      });
    });
    Array.prototype.forEach.call(document.querySelectorAll("[data-gallery]"), function (place) {
      fetch(place.getAttribute("data-gallery"), { cache: "no-cache" })
        .then(function (answer) { if (!answer.ok) { throw new Error("not there"); } return answer.json(); })
        .then(function (data) {
          var count = fill(place, data);
          Array.prototype.forEach.call(document.querySelectorAll("[data-gallery-count]"), function (element) {
            element.textContent = count === 1 ? "1 show" : count + " shows";
          });
          settleAll();
          var named = location.hash.length > 1 ? document.getElementById(location.hash.slice(1)) : null;
          if (named && place.contains(named)) { named.classList.add("selected"); named.scrollIntoView(); }
        })
        .catch(function () {
          place.textContent = "";
          place.appendChild(make("li", "gallery-empty", "The list of shows could not be read. Load the page again in a moment."));
        });
    });
  }

  if (document.readyState === "loading") { document.addEventListener("DOMContentLoaded", start); } else { start(); }
})();
