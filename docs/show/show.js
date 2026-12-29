// The page a shared show link opens. It reads the show in this page's own link and draws it; the reading and
// the drawing are in assets/show-core.js. The link is a stranger's data: every value is checked and brought
// into range there, and text only ever reaches the page as text.
//
// A link from the community shows may name a sound after the show (spec/community-sound.md). When it does,
// and names it as the contract says, the page offers to play it, from community/sounds/ of this site and
// from nowhere else, and hands it on to the app. A link that names one badly is a link without a sound.
(function () {
  "use strict";
  var core = window.LightShow;
  function part(id) { return document.getElementById(id); }

  function show(found, link) {
    var about = core.describe(found), title = found.name || "A light show", sound = link.sound;
    part("name").textContent = title;
    document.title = title + ", a light show for Light of Huedot";
    part("summary").textContent = about.stepsText + ", a loop of " + about.loopText + ". Shared from Light of Huedot.";
    part("open").setAttribute("href", core.appLink(link.token, sound));
    part("flash").hidden = !about.flashing;
    if (sound) {
      part("sound-size").textContent = core.size(sound.size);
      // A sound is named after its show, and so is the show's card in the gallery.
      part("sound-card").setAttribute("href", "../community/#" + sound.file.slice(0, sound.file.lastIndexOf(".")));
      core.listen(part("listen"), "../community/sounds/" + sound.file, "", function () { part("sound-failed").hidden = false; });
      part("sound").hidden = false;
      part("sound-asked").hidden = false;
    }

    var player = core.mount(part("stage"), found), button = part("toggle");
    button.addEventListener("click", function () {
      // As on a card of the gallery: stopping the preview stops the sound with it.
      if (player.playing) { player.stop(); core.quiet(); } else { player.play(); }
      button.textContent = player.playing ? "Stop the preview" : "Play the preview";
      button.setAttribute("aria-pressed", player.playing ? "true" : "false");
    });
    part("found").hidden = false;
  }

  function start() {
    var link = core.fragment(location.hash.replace(/^#/, ""));
    part("found").hidden = true;
    part("missing").hidden = true;
    part("stage").textContent = "";
    if (!core.canDecode()) { part("missing").hidden = false; return; }
    core.decode(link.token).then(function (found) { show(found, link); }, function () { part("missing").hidden = false; });
  }
  window.addEventListener("hashchange", function () { location.reload(); });
  start();
})();
