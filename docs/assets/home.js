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

  const viewer = document.querySelector(".reef-viewer");
  if (viewer) setupReefViewer(viewer);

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

// Both dates use the same camera in source pixels. The divider clips the
// second view in screen space, so moving it never shifts either photograph.
function setupReefViewer(viewer) {
  const frame = viewer.querySelector(".reef-pair");
  const layers = [...frame.querySelectorAll(".reef-layer")];
  const slider = frame.querySelector("input");
  const views = viewer.querySelectorAll(".reef-dates button");
  const zoomIn = viewer.querySelector("#reef-in");
  const zoomOut = viewer.querySelector("#reef-out");
  const scaleLabel = viewer.querySelector("#reef-scale");
  const status = viewer.querySelector("#reef-status");
  const expand = viewer.querySelector("#reef-expand");
  const dialog = document.getElementById("reef-lightbox");

  // The tile grid comes from scripts/01_prepare_plot_b_tiles.R.
  const width = 30208, height = 11776;
  const tileSize = 1024;
  const overlap = 2;
  const clamp = (n, min, max) => Math.min(max, Math.max(min, n));
  let centerX = width / 2, centerY = height / 2;
  let zoom = 1;
  let scale, fit, frameWidth, frameHeight;
  let tileTimer;
  let fillOnOpen = false;

  function showComparison() {
    const earlier = Number(slider.value);
    frame.style.setProperty("--reveal", earlier + "%");
    slider.setAttribute("aria-valuetext",
      earlier + "% " + views[0].textContent + ", " + (100 - earlier) + "% " + views[2].textContent);
    views.forEach(button => {
      button.setAttribute("aria-pressed", button.dataset.reveal === slider.value);
    });
  }
  slider.oninput = showComparison;
  views.forEach(button => {
    button.onclick = () => {
      slider.value = button.dataset.reveal;
      showComparison();
    };
  });
  showComparison();

  // Keep the overview beneath the tiles. Load both dates for the visible
  // rectangle so the user can move the divider without waiting for a download.
  const tiles = new Map();
  let loadingTimer;
  const isLoading = () => [...tiles.values()].some(image => image.style.visibility === "hidden");

  function addTile(layer, src, x, y, step) {
    const span = tileSize * step;
    const image = new Image();
    image.alt = "";
    image.style.visibility = "hidden";
    image.style.left = x * span / width * 100 + "%";
    image.style.top = y * span / height * 100 + "%";
    image.style.width = Math.min(span + overlap * step, width - x * span) / width * 100 + "%";
    image.style.height = Math.min(span + overlap * step, height - y * span) / height * 100 + "%";
    image.onload = () => {
      image.style.visibility = "visible";
      if (status.textContent === "Loading detail…" && !isLoading()) status.hidden = true;
    };
    image.onerror = () => {
      if (!image.isConnected) return;
      clearTimeout(loadingTimer);
      status.textContent = "Some close-ups couldn’t load. The overview is still available.";
      status.hidden = false;
      tiles.delete(src);
      image.remove();
    };
    layer.querySelector(".reef-image").append(image);
    tiles.set(src, image);
    image.src = src;
  }

  function loadTiles() {
    // Choose the coarsest layer within 15% of display resolution, up to 2×
    // screen density. The overview already covers the first 2,360 pixels.
    const density = scale * Math.min(window.devicePixelRatio, 2);
    const step = [8, 4, 2, 1].find(n => density * n <= 1.15) || 1;
    const span = tileSize * step;
    const left = Math.max(0, centerX - frameWidth / (2 * scale));
    const right = Math.min(width, centerX + frameWidth / (2 * scale));
    const top = Math.max(0, centerY - frameHeight / (2 * scale));
    const bottom = Math.min(height, centerY + frameHeight / (2 * scale));
    const needed = new Set();

    if (zoom > 1 && density * width > 2360) {
      for (let y = Math.floor(top / span); y * span < bottom; y++) {
        for (let x = Math.floor(left / span); x * span < right; x++) {
          for (const layer of layers) {
            const src = "assets/coki/plot-b-detail/" + layer.dataset.date + "/" + step + "/" + x + "-" + y + ".webp";
            needed.add(src);
            if (tiles.has(src)) continue;
            addTile(layer, src, x, y, step);
          }
        }
      }
    }
    for (const [src, image] of tiles) {
      if (!needed.has(src)) {
        image.remove();
        tiles.delete(src);
      }
    }
    if (isLoading()) {
      loadingTimer = setTimeout(() => {
        if (!isLoading()) return;
        status.textContent = "Loading detail…";
        status.hidden = false;
      }, 350);
    }
  }

  function draw() {
    // At fit, letterbox the reef if the screen has a different aspect ratio.
    // Once zoomed in, clamp each axis so panning never leaves the reef.
    const maxZoom = 1 / fit;
    zoom = clamp(zoom, 1, maxZoom);
    scale = fit * zoom;
    const halfWidth = Math.min(width / 2, frameWidth / (2 * scale));
    const halfHeight = Math.min(height / 2, frameHeight / (2 * scale));
    centerX = clamp(centerX, halfWidth, width - halfWidth);
    centerY = clamp(centerY, halfHeight, height - halfHeight);
    for (const layer of layers) {
      const image = layer.querySelector(".reef-image");
      image.style.width = width * scale + "px";
      image.style.height = height * scale + "px";
      image.style.left = frameWidth / 2 - centerX * scale + "px";
      image.style.top = frameHeight / 2 - centerY * scale + "px";
    }
    frame.classList.toggle("zoomed", zoom > 1);
    zoomOut.disabled = zoom === 1;
    zoomIn.disabled = zoom === maxZoom;
    const gap = Math.max(0, (frameHeight - height * scale) / 2);
    frame.style.setProperty("--reef-gap", gap + "px");
    scaleLabel.textContent = Number(zoom.toFixed(1)) + "×";
    status.hidden = true;
    clearTimeout(loadingTimer);
    clearTimeout(tileTimer);
    tileTimer = setTimeout(loadTiles, zoom === 1 ? 0 : 80);
  }

  function resize() {
    frameWidth = frame.clientWidth;
    frameHeight = frame.clientHeight;
    if (!frameWidth || !frameHeight) return;
    fit = Math.min(frameWidth / width, frameHeight / height);
    // On a tall phone, open the overview large enough to fill the screen.
    // Preserve any existing close-up. Reset still fits the whole survey.
    if (fillOnOpen && (dialog.open || document.fullscreenElement === viewer)) {
      zoom = Math.max(frameWidth / width, frameHeight / height) / fit;
      fillOnOpen = false;
    }
    draw();
  }
  resize();
  new ResizeObserver(resize).observe(frame);

  // Keep the same reef feature under the cursor or midpoint of a pinch.
  // Coordinates are measured from the center of the viewer in CSS pixels.
  function zoomBy(factor, x = 0, y = 0) {
    zoom = clamp(zoom * factor, 1, 1 / fit);
    centerX += x / scale - x / (fit * zoom);
    centerY += y / scale - y / (fit * zoom);
    draw();
  }
  function reset() {
    zoom = 1;
    slider.value = 50;
    showComparison();
    draw();
  }
  zoomIn.onclick = () => zoomBy(2);
  zoomOut.onclick = () => zoomBy(.5);
  viewer.querySelector("#reef-reset").onclick = reset;
  frame.addEventListener("wheel", event => {
    if (!event.ctrlKey && zoom === 1 && event.deltaY > 0) return;
    event.preventDefault();
    const box = frame.getBoundingClientRect();
    const delta = event.deltaY * (event.deltaMode ? 16 : 1);
    zoomBy(Math.exp(-clamp(delta, -200, 200) * .003),
           event.clientX - box.left - frameWidth / 2, event.clientY - box.top - frameHeight / 2);
  }, {passive: false});

  frame.onkeydown = event => {
    if (event.target === slider) return;
    const move = Math.min(frameWidth, frameHeight) / (4 * scale);
    switch (event.key) {
      case "+": case "=": zoomBy(2); break;
      case "-": zoomBy(.5); break;
      case "Home": reset(); break;
      case "ArrowLeft": centerX -= move; draw(); break;
      case "ArrowRight": centerX += move; draw(); break;
      case "ArrowUp": centerY -= move; draw(); break;
      case "ArrowDown": centerY += move; draw(); break;
      default: return;
    }
    event.preventDefault();
  };

  // At the overview, a drag anywhere still moves the slider. After zooming,
  // grab the divider to compare dates or grab the photograph to pan.
  const pointers = new Map();
  let sliding = false;
  function revealAt(x) {
    slider.value = clamp(100 * (x - frame.getBoundingClientRect().left) / frameWidth, 0, 100);
    showComparison();
  }
  frame.onpointerdown = event => {
    if (event.button !== 0 || pointers.size >= 2) return;
    frame.setPointerCapture(event.pointerId);
    pointers.set(event.pointerId, event);
    sliding = pointers.size === 1 && (zoom === 1 || !!event.target.closest(".reef-divider"));
    if (sliding && event.pointerType === "mouse") revealAt(event.clientX);
  };
  frame.onpointermove = event => {
    const old = pointers.get(event.pointerId);
    if (!old) return;
    pointers.set(event.pointerId, event);
    if (sliding) {
      revealAt(event.clientX);
    } else if (pointers.size === 2) {
      const other = [...pointers.values()].find(p => p.pointerId !== event.pointerId);
      const distance = p => Math.hypot(p.clientX - other.clientX, p.clientY - other.clientY);
      const before = distance(old), after = distance(event);
      if (!before || !after) return;
      const box = frame.getBoundingClientRect();
      centerX -= (event.clientX - old.clientX) / (2 * scale);
      centerY -= (event.clientY - old.clientY) / (2 * scale);
      zoomBy(after / before,
             (event.clientX + other.clientX - frameWidth) / 2 - box.left,
             (event.clientY + other.clientY - frameHeight) / 2 - box.top);
    } else {
      centerX -= (event.clientX - old.clientX) / scale;
      centerY -= (event.clientY - old.clientY) / scale;
      draw();
    }
  };
  frame.onpointerup = event => {
    if (sliding && pointers.has(event.pointerId)) revealAt(event.clientX);
    pointers.delete(event.pointerId);
  };
  frame.onpointercancel = frame.onlostpointercapture = event => pointers.delete(event.pointerId);

  // Keep this same viewer and its position if element fullscreen is unavailable.
  function labelScreen() {
    const full = document.fullscreenElement === viewer || dialog.open;
    expand.setAttribute("aria-pressed", full);
    expand.querySelector("span").textContent = full ? "Exit full screen" : "Full screen";
  }
  document.addEventListener("fullscreenchange", labelScreen);
  dialog.onclose = () => {
    dialog.before(viewer);
    labelScreen();
    expand.focus({preventScroll: true});
  };
  expand.onclick = async () => {
    if (dialog.open) return dialog.close();
    if (document.fullscreenElement === viewer) return document.exitFullscreen();
    fillOnOpen = zoom === 1;
    if (document.fullscreenEnabled && viewer.requestFullscreen) {
      try {
        await viewer.requestFullscreen();
        return;
      } catch {
        // Some browsers advertise fullscreen but restrict which elements can use it.
      }
    }
    dialog.append(viewer);
    dialog.showModal();
    labelScreen();
    expand.focus({preventScroll: true});
  };
}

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
