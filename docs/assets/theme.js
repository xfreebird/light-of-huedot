// The appearance of the site, and the menu of the bar on a narrow screen. Loaded in the head of every page,
// so that a page is never drawn in the wrong colours first.
//
// The site follows the system's light or dark setting. The switch in the bar overrides it, and that one
// choice ("light" or "dark") is kept in this browser's local storage under "theme". Choosing what the system
// would show anyway removes it again. Nothing else is stored, and nothing is sent anywhere.
(function () {
  "use strict";
  var root = document.documentElement, KEY = "theme";
  var dark = window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;

  function chosen() {
    try {
      var value = window.localStorage.getItem(KEY);
      return value === "light" || value === "dark" ? value : null;
    } catch (error) { return null; }
  }
  function system() { return dark && dark.matches ? "dark" : "light"; }
  function apply() {
    var choice = chosen();
    if (choice) { root.setAttribute("data-theme", choice); } else { root.removeAttribute("data-theme"); }
  }
  function choose(value) {
    try {
      if (value === system()) { window.localStorage.removeItem(KEY); } else { window.localStorage.setItem(KEY, value); }
    } catch (error) { /* Storage is switched off: the choice lasts for this page. */ }
    if (chosen() === null && value !== system()) { root.setAttribute("data-theme", value); } else { apply(); }
  }

  root.classList.add("js");
  apply();

  document.addEventListener("DOMContentLoaded", function () {
    var toggle = document.querySelector(".theme-toggle");
    if (toggle) {
      var now = function () { return root.getAttribute("data-theme") || system(); };
      var describe = function () {
        var text = now() === "dark" ? "Switch to the light appearance" : "Switch to the dark appearance";
        toggle.setAttribute("aria-label", text);
        toggle.setAttribute("title", text);
      };
      toggle.hidden = false;
      describe();
      toggle.addEventListener("click", function () { choose(now() === "dark" ? "light" : "dark"); describe(); });
      if (dark && dark.addEventListener) { dark.addEventListener("change", function () { apply(); describe(); }); }
    }

    var header = document.querySelector(".site-header"), menu = document.querySelector(".menu-button");
    if (header && menu) {
      var set = function (open) {
        header.classList.toggle("open", open);
        menu.setAttribute("aria-expanded", open ? "true" : "false");
      };
      menu.hidden = false;
      menu.addEventListener("click", function () { set(!header.classList.contains("open")); });
      // On the whole page, not only in the bar: a browser that does not focus a button it was clicked on
      // would otherwise never hear the key.
      document.addEventListener("keydown", function (event) {
        if (event.key === "Escape" && header.classList.contains("open")) { set(false); menu.focus(); }
      });
      document.addEventListener("click", function (event) {
        if (header.classList.contains("open") && !header.contains(event.target)) { set(false); }
      });
    }
  });
})();
