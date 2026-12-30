// The homepage is static. All survey values come from the R render.
(() => {
  const photos = Array.from(document.querySelectorAll(".hero-shot"));
  let current = 0;
  document.querySelectorAll(".photo-nav button").forEach((button, index) => {
    button.addEventListener("click", () => {
      photos[current].hidden = true;
      current = (current + (index ? 1 : -1) + photos.length) % photos.length;
      photos[current].hidden = false;
      const number = n => String(n).padStart(2, "0");
      document.getElementById("photo-index").textContent = number(current + 1) + " / " + number(photos.length);
    });
  });

  const scenes = document.querySelectorAll(".story-photos img");
  document.querySelectorAll(".story-copy details").forEach((step, index) => {
    step.addEventListener("toggle", () => {
      if (step.open) scenes.forEach((photo, i) => { photo.hidden = i !== index; });
    });
  });

  const comparison = document.querySelector(".reef-pair input");
  if (comparison) {
    const views = document.querySelectorAll(".reef-dates button");
    function showComparison() {
      const earlier = Number(comparison.value);
      comparison.parentElement.style.setProperty("--reveal", earlier + "%");
      comparison.setAttribute("aria-valuetext",
        earlier + "% " + views[0].textContent + ", " + (100 - earlier) + "% " + views[2].textContent);
      views.forEach(button => {
        button.setAttribute("aria-pressed", button.dataset.reveal === comparison.value);
      });
    }
    comparison.oninput = showComparison;
    views.forEach(button => {
      button.onclick = () => {
        comparison.value = button.dataset.reveal;
        showComparison();
      };
    });
    showComparison();
  }

  // Leave the rendered counts intact for readers who prefer less motion.
  if (!window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
    const stats = document.querySelector(".shore-stats");
    const counters = stats.querySelectorAll("[data-count]");
    const watch = new IntersectionObserver(entries => {
      if (!entries.some(entry => entry.isIntersecting)) return;
      watch.disconnect();
      const start = performance.now();
      function count(now) {
        const progress = Math.min(1, Math.max(0, (now - start) / 850));
        for (const item of counters) {
          const value = Math.round(Number(item.dataset.count) * (1 - (1 - progress) ** 3));
          item.textContent = value.toLocaleString("en-US");
        }
        if (progress < 1) requestAnimationFrame(count);
      }
      requestAnimationFrame(count);
    });
    watch.observe(stats);
  }
})();

// Leaflet calls this after it has drawn the GPS boundaries and loaded the data.
window.connectCokiMap = function(map, data) {
  const byId = id => document.getElementById(id);
  const sites = Array.from(document.querySelectorAll("[data-site]"));
  const metrics = document.querySelectorAll("[data-metric]");
  const slider = byId("visit");
  const chart = byId("survey-chart");
  const record = byId("survey-record");
  const limits = document.querySelectorAll(".survey-trend .visit-limits span");
  const boundaries = new Map();
  const fieldNotes = new Map();
  const allSites = L.latLngBounds([]);
  let metric = "survival";
  let visits = [];

  // Reuse the full field summary in the side panel. On a phone the original
  // polygon popups would cover most of the map. Corner markers keep their popups.
  sites.forEach(button => {
    const name = button.dataset.site;
    const polygon = map.layerManager.getLayer("shape", name);
    boundaries.set(name, polygon);
    allSites.extend(polygon.getBounds());
    fieldNotes.set(name, polygon.getPopup().getContent());
    polygon.unbindPopup();
    polygon.on("click", () => selectSite(name));
    button.onclick = () => selectSite(name);
  });

  function fitSites() {
    map.invalidateSize();
    map.fitBounds(allSites, {padding: [25, 32], animate: false});
  }
  // Recalculate the map viewport when the field notes expand beside it.
  const sizeObserver = new ResizeObserver(() => map.invalidateSize());
  sizeObserver.observe(map.getContainer());
  const viewButton = byId("map-view");
  function labelView() {
    viewButton.textContent = map.getBounds().contains(allSites) ? "Zoom to site" : "Show all sites";
  }
  viewButton.onclick = () => {
    if (map.getBounds().contains(allSites)) {
      const site = boundaries.get(byId("site-name").textContent);
      map.fitBounds(site.getBounds(), {padding: [40, 40], animate: false});
    } else {
      fitSites();
    }
    labelView();
  };
  map.on("moveend", labelView);

  function selectSite(name) {
    for (const button of sites) {
      const active = name === button.dataset.site;
      button.setAttribute("aria-pressed", active);
      const polygon = boundaries.get(button.dataset.site);
      polygon.setStyle({weight: active ? 4 : 2, color: active ? "#fff" : polygon.options.fillColor,
                        fillOpacity: active ? 0.8 : 0.35});
    }
    const shape = boundaries.get(name);
    const group = map.layerManager.getLayerGroup("Coki boundaries");
    if (!map.hasLayer(group)) map.addLayer(group);
    if (!map.getBounds().contains(shape.getBounds())) fitSites();
    shape.bringToFront();
    labelView();

    visits = data.visits.filter(row => row.site === name);
    byId("site-name").textContent = name;
    const note = data.notes.find(row => row.site === name).note;
    byId("visit-note").hidden = !note;
    byId("visit-note").textContent = note;
    record.open = false;
    record.querySelector("div").innerHTML = fieldNotes.get(name);
    document.querySelector(".site-report-link").href = "coral_survivorship_report.html#" +
      name.toLowerCase().replace(" ", "-");
    slider.max = visits.length - 1;
    slider.value = slider.max;
    slider.disabled = visits.length < 2;
    limits[0].textContent = visits[0].date;
    limits[1].textContent = visits.at(-1).date;
    updateVisit();
  }

  function formatValue(value) {
    if (value == null) return "No measurement";
    if (metric === "area") return value.toFixed(4) + " m²";
    return value.toFixed(metric === "survival" ? 1 : 4) + "%";
  }

  // Equal spacing represents visits. Break the line at a missing measurement.
  function drawTrend(selected) {
    const values = visits.map(v => v[metric]);
    const max = metric === "survival" ? 100 : Math.max(...values.filter(v => v != null));
    const x = i => values.length === 1 ? 180 : 10 + i * 340 / (values.length - 1);
    const y = value => 90 - (max > 0 ? 78 * value / max : 0);
    let path = "";
    let points = "";
    values.forEach((value, i) => {
      if (value == null) return;
      const command = values[i - 1] == null ? "M" : "L";
      path += command + x(i) + "," + y(value);
      points += '<circle cx="' + x(i) + '" cy="' + y(value) + '" r="' +
        (selected === i ? 6 : 3.5) + '" class="' + (selected === i ? "chosen" : "") + '"/>';
    });
    chart.innerHTML = '<path class="grid-lines" d="M10 12H350 M10 51H350 M10 90H350"/>' +
      '<path class="date-line" d="M' + x(selected) + ' 8V94"/><path d="' + path + '"/>' + points;
    chart.setAttribute("aria-label", visits[0].site + " " + metric + " by survey. " +
      visits.map(v => v.date + ", " + formatValue(v[metric])).join(". "));
  }

  // Compare with the first complete visit, using percentage points for both
  // percentages. Changes in total mapped area can include new plantings.
  function changeSinceStart(i) {
    const first = visits[0][metric];
    const current = visits[i][metric];
    if (current == null || first == null) return "";
    if (i === 0) return "First complete survey";
    const units = metric === "area" ? " m²" : " percentage points";
    const change = Number((current - first).toFixed(metric === "survival" ? 1 : 4));
    const amount = change === 0 ? "No change" : (change > 0 ? "+" : "") + change + units;
    return amount + " since " + visits[0].date;
  }

  function updateVisit() {
    const i = Number(slider.value);
    const visit = visits[i];
    byId("visit-date").textContent = visit.date;
    byId("site-value").textContent = formatValue(visit[metric]);
    slider.setAttribute("aria-valuetext", visit.date + ", " + metric + " " + formatValue(visit[metric]));
    const summaries = {
      survival: visit.living.toLocaleString("en-US") + " of " + visit.baseline.toLocaleString("en-US") +
        " original corals had living descendants." +
        (visit.unresolved ? " Unresolved matches: " + visit.unresolved + "." : ""),
      area: "Mapped area of all outplants present at this visit, including later plantings.",
      cover: "Share of the " + visit.footprint + " m² site covered by outplants."
    };
    byId("site-summary").textContent = visit[metric] == null ?
      "No measurement was reported for this visit." : summaries[metric];
    byId("site-change").textContent = changeSinceStart(i);
    metrics.forEach(button => button.setAttribute("aria-pressed", button.dataset.metric === metric));
    drawTrend(i);
  }

  metrics.forEach(button => {
    button.onclick = () => { metric = button.dataset.metric; updateVisit(); };
  });
  slider.oninput = updateVisit;
  chart.onclick = event => {
    const box = chart.getBoundingClientRect();
    slider.value = Math.round(((event.clientX - box.left) * 360 / box.width - 10) / 340 * (visits.length - 1));
    updateVisit();
  };

  fitSites();
  selectSite("Coki E");
  window.addEventListener("resize", fitSites);
};
