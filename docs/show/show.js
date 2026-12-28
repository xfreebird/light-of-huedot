// The page a shared show link opens. It reads the show in this page's own link and draws it; the reading and
// the drawing are in assets/show-core.js. The link is a stranger's data: every value is checked and brought
// into range there, and text only ever reaches the page as text.
(function () {
  "use strict";
  var core = window.LightShow;
  function part(id) { return document.getElementById(id); }

  function show(found, token) {
    var about = core.describe(found), title = found.name || "A light show";
    part("name").textContent = title;
    document.title = title + ", a light show for Light of Huedot";
    part("summary").textContent = about.stepsText + ", a loop of " + about.loopText + ". Shared from Light of Huedot.";
    part("open").setAttribute("href", core.appLink(token));
    part("flash").hidden = !about.flashing;

    var player = core.mount(part("stage"), found), button = part("toggle");
    button.addEventListener("click", function () {
      if (player.playing) { player.stop(); } else { player.play(); }
      button.textContent = player.playing ? "Stop the preview" : "Play the preview";
      button.setAttribute("aria-pressed", player.playing ? "true" : "false");
    });
    part("found").hidden = false;
  }

  function start() {
    var token = location.hash.replace(/^#/, "");
    part("found").hidden = true;
    part("missing").hidden = true;
    part("stage").textContent = "";
    if (!core.canDecode()) { part("missing").hidden = false; return; }
    core.decode(token).then(function (found) { show(found, token); }, function () { part("missing").hidden = false; });
  }
  window.addEventListener("hashchange", function () { location.reload(); });
  start();
})();
