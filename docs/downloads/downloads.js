// The Downloads page. The cards are written in the page and say "not released yet"; this reads
// downloads.json beside the page (its shape is described in README.md in this folder) and puts into each card
// what the file knows: the link to the store, and the files of the release. If the file cannot be read the
// page stays as it is written.
(function () {
  "use strict";

  function make(tag, className, text) {
    var element = document.createElement(tag);
    if (className) { element.className = className; }
    if (text !== undefined) { element.textContent = text; }
    return element;
  }
  function words(value) { return typeof value === "string" && value.trim() ? value.trim() : ""; }
  // Only an https address becomes a link.
  function address(value) { return typeof value === "string" && /^https:\/\/[^\s"'<>]+$/.test(value) ? value : ""; }
  function size(bytes) {
    if (typeof bytes !== "number" || !isFinite(bytes) || bytes <= 0) { return ""; }
    return bytes >= 1000000 ? (bytes / 1000000).toFixed(1) + " MB" : Math.max(1, Math.round(bytes / 1000)) + " kB";
  }

  function fileRow(file) {
    var to = address(file && file.url), label = words(file && file.label);
    if (!to || !label) { return null; }
    var item = make("li", "file"), link = make("a");
    link.href = to;
    link.appendChild(make("b", "", label));
    if (words(file.what)) { link.appendChild(make("small", "", words(file.what))); }
    var facts = [words(file.version), words(file.architecture), size(file.size)].filter(Boolean);
    if (facts.length) { link.appendChild(make("small", "", facts.join(" · "))); }
    item.appendChild(link);
    if (typeof file.sha256 === "string" && /^[0-9a-f]{64}$/.test(file.sha256)) {
      var check = make("details");
      check.appendChild(make("summary", "", "SHA-256 of " + label));
      check.appendChild(make("code", "", file.sha256));
      item.appendChild(check);
    }
    return item;
  }

  // Returns whether the card now offers something to get. A card's data-store is the text of its store
  // button; a platform without a store (Linux) has none, and its "not released yet" gives way to the files.
  function fillCard(card, entry) {
    var store = card.querySelector("[data-store]"), list = card.querySelector("[data-files]"), offers = false;
    var rows = (entry && Array.isArray(entry.files) ? entry.files : []).map(fileRow).filter(Boolean);
    var button = store ? store.getAttribute("data-store") : "", to = entry ? address(entry.store) : "";
    if (store && button && to) {
      var link = make("a", "button primary", button);
      link.href = to;
      store.textContent = "";
      store.appendChild(link);
      offers = true;
    } else if (store && !button && rows.length) {
      store.hidden = true;
    }
    if (list && rows.length) {
      list.textContent = "";
      rows.forEach(function (row) { list.appendChild(row); });
      list.hidden = false;
      offers = true;
      // A line of the card that only holds while there are no files goes away.
      Array.prototype.forEach.call(card.querySelectorAll("[data-before-files]"), function (line) { line.hidden = true; });
    }
    return offers;
  }

  function fill(data) {
    var platforms = data && typeof data.platforms === "object" && data.platforms ? data.platforms : {}, offers = false;
    Array.prototype.forEach.call(document.querySelectorAll("[data-platform]"), function (card) {
      if (fillCard(card, platforms[card.getAttribute("data-platform")])) { offers = true; }
    });
    if (!offers) { return; }
    var version = words(data.version), place = document.getElementById("version");
    if (version && place) { place.textContent = version; }
    var notice = document.getElementById("unreleased");
    if (notice) { notice.hidden = true; }
    var release = address(data.release), released = document.getElementById("released");
    if (released && (version || release)) {
      released.textContent = version ? "Version " + version + (/^\d{4}-\d{2}-\d{2}$/.test(data.date || "") ? ", released on " + data.date : "") + ". " : "";
      if (release) {
        var link = make("a", "", "What changed, on GitHub");
        link.href = release;
        released.appendChild(link);
        released.appendChild(document.createTextNode("."));
      }
      released.hidden = false;
    }
  }

  // The tabs: the one for the card in the address, or for the device this page is read on, is marked.
  function guess() {
    var agent = navigator.userAgent || "";
    if (/Android/i.test(agent)) { return "android"; }
    if (/iPhone|iPad|iPod/i.test(agent) || (/Macintosh/i.test(agent) && navigator.maxTouchPoints > 1)) { return "ios"; }
    if (/Macintosh|Mac OS X/i.test(agent)) { return "mac"; }
    if (/Windows/i.test(agent)) { return "windows"; }
    if (/Linux|X11/i.test(agent)) { return "linux"; }
    return "";
  }
  function mark(id) {
    Array.prototype.forEach.call(document.querySelectorAll(".platform-tabs a"), function (tab) {
      if (tab.getAttribute("href") === "#" + id) { tab.setAttribute("aria-current", "true"); } else { tab.removeAttribute("aria-current"); }
    });
    Array.prototype.forEach.call(document.querySelectorAll("[data-platform]"), function (card) {
      card.classList.toggle("selected", card.id === id);
    });
  }
  function fromAddress() {
    var id = location.hash.slice(1), card = /^[a-z]+$/.test(id) ? document.getElementById(id) : null;
    return card && card.hasAttribute("data-platform") ? id : "";
  }

  function start() {
    mark(fromAddress() || guess());
    window.addEventListener("hashchange", function () { var id = fromAddress(); if (id) { mark(id); } });
    fetch("downloads.json", { cache: "no-cache" })
      .then(function (answer) { if (!answer.ok) { throw new Error("not there"); } return answer.json(); })
      .then(fill)
      .catch(function () { /* The page already says that nothing is released yet. */ });
  }

  if (document.readyState === "loading") { document.addEventListener("DOMContentLoaded", start); } else { start(); }
})();
