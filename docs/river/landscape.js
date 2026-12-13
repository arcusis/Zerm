// Day/night, motion controls, and the voice travelling from the microphone.
(() => {
  const canvas = document.getElementById("river-canvas");
  if (!canvas) return;

  const context = canvas.getContext("2d");
  const hero = canvas.closest(".hero");
  const motionButton = document.getElementById("motion-toggle");
  const skyButtons = [...document.querySelectorAll("[data-sky-mode]")];
  const narrow = window.matchMedia("(max-width: 860px)");
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

  const PALETTE = {
    day: { bar: "#f6ffd0", glow: "#c8f736", spark: "#ffffff" },
    night: { bar: "#a9ffd2", glow: "#3fe8b0", spark: "#e6ff8a" },
  };

  // Storage can be blocked; the controls still work for the current visit.
  const store = {
    get(key) {
      try { return localStorage.getItem(key); } catch { return null; }
    },
    set(key, value) {
      try { localStorage.setItem(key, value); } catch { /* not persisted */ }
    },
  };

  let scene = null;
  const savedSky = store.get("zerm-sky");
  let skyMode = ["day", "night"].includes(savedSky) ? savedSky : "auto";
  let paused = reducedMotion.matches || store.get("zerm-motion") === "paused";
  let visible = true;
  let frame = 0;
  let clock = 2.4;
  let previous = 0;

  function currentSky() {
    if (skyMode !== "auto") return skyMode;
    const hour = new Date().getHours();
    return hour >= 6 && hour < 18 ? "day" : "night";
  }

  function applySky() {
    const sky = currentSky();
    const template = document.getElementById("night-art");
    if (sky === "night" && template) {
      template.replaceWith(template.content);
    }
    document.body.dataset.sky = sky;
    skyButtons.forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.skyMode === skyMode));
    });
    draw();
  }

  function applyMotion() {
    motionButton.textContent = paused ? "Play motion" : "Pause motion";
    cancelAnimationFrame(frame);
    previous = 0;
    if (scene && !paused && visible && !document.hidden) frame = requestAnimationFrame(tick);
    else draw();
  }

  function tick(now) {
    if (now - previous < 1000 / 30) {
      frame = requestAnimationFrame(tick);
      return;
    }
    if (previous) clock += Math.min(now - previous, 60) / 1000;
    previous = now;
    draw();
    frame = requestAnimationFrame(tick);
  }

  // Maps normalised artwork coordinates onto the canvas, mirroring the CSS
  // object-fit: cover rules for the image underneath.
  function placement(layout) {
    const [imageWidth, imageHeight] = scene[layout].size;
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    const boxHeight = layout === "tall" ? Math.min(height, window.innerWidth * 1.71) : height;
    const scale = Math.max(width / imageWidth, boxHeight / imageHeight);
    const drawnWidth = imageWidth * scale;
    const drawnHeight = imageHeight * scale;
    const left = (width - drawnWidth) * (layout === "tall" ? 0.5 : 0.7);
    const top = height - drawnHeight;
    return { x: (u) => left + u * drawnWidth, y: (v) => top + v * drawnHeight, drawnWidth, drawnHeight };
  }

  // A speech-like envelope: syllables inside phrases, never perfectly periodic.
  function voice(position, time) {
    const syllable = Math.abs(Math.sin(position * 31 - time * 4.2));
    const phrase = 0.55 + 0.45 * Math.sin(position * 9 - time * 1.3);
    const grain = 0.75 + 0.25 * Math.sin(position * 137 + time * 7);
    return 0.12 + syllable * phrase * grain;
  }

  // The voice leaves the microphone and travels down the staff to the viewer.
  function drawVoiceLine(place, path, colors) {
    const steps = 10;
    context.beginPath();
    for (let i = 0; i < path.length - 1; i += 1) {
      for (let step = 0; step < steps; step += 1) {
        const mix = step / steps;
        const [u, v, , unit] = path[i].map((value, k) => value + (path[i + 1][k] - value) * mix);
        const along = (i + mix) / (path.length - 1);
        const height = place.drawnHeight * unit * 0.55 * voice(along, clock) * Math.sin(Math.PI * along) ** 0.5;
        const wave = Math.sin(along * 420 - clock * 11);
        context.lineTo(place.x(u), place.y(v) - height * wave);
      }
    }
    context.globalAlpha = 0.9;
    context.shadowBlur = 12;
    context.strokeStyle = colors.bar;
    context.lineWidth = 2;
    context.stroke();
  }

  function drawSoundRings(place, mic, colors) {
    const x = place.x(mic.x);
    const y = place.y(mic.top + (mic.bottom - mic.top) * 0.33);
    const width = mic.width * place.drawnWidth;
    context.strokeStyle = colors.bar;
    context.shadowBlur = 8;
    context.lineWidth = 3;
    for (let ring = 0; ring < 3; ring += 1) {
      const progress = (clock * 0.35 + ring / 3) % 1;
      context.globalAlpha = 0.7 * Math.sin(Math.PI * progress);
      for (const side of [0, Math.PI]) {
        context.beginPath();
        context.arc(x, y, width * (0.46 + 0.38 * progress), side - 0.5, side + 0.5);
        context.stroke();
      }
    }
  }

  function drawSparks(colors, night) {
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    context.fillStyle = colors.spark;
    context.shadowColor = colors.glow;
    context.shadowBlur = night ? 12 : 4;
    for (let i = 0; i < (night ? 34 : 18); i += 1) {
      const x = ((i * 0.618 + Math.sin(clock * 0.13 + i) * 0.025 + 1) % 1) * width;
      const y = height * (0.66 + ((i * 0.377) % 0.3)) + Math.sin(clock * 0.7 + i * 2.1) * 9;
      context.globalAlpha = 0.25 + 0.55 * Math.abs(Math.sin(clock * 0.9 + i));
      context.beginPath();
      context.arc(x, y, night ? 1.9 : 1.3, 0, Math.PI * 2);
      context.fill();
    }
  }

  function draw() {
    if (!scene) return;
    const ratio = Math.min(window.devicePixelRatio || 1, 2);
    const width = Math.round(canvas.clientWidth * ratio);
    const height = Math.round(canvas.clientHeight * ratio);
    if (canvas.width !== width || canvas.height !== height) {
      canvas.width = width;
      canvas.height = height;
    }
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    context.clearRect(0, 0, width, height);
    const sky = document.body.dataset.sky;
    const layout = narrow.matches ? "tall" : "wide";
    const place = placement(layout);
    context.lineCap = "round";
    context.shadowColor = PALETTE[sky].glow;
    drawSoundRings(place, scene[layout].mic, PALETTE[sky]);
    drawVoiceLine(place, scene[layout].river, PALETTE[sky]);
    drawSparks(PALETTE[sky], sky === "night");
    context.globalAlpha = 1;
    context.shadowBlur = 0;
  }

  skyButtons.forEach((button) => {
    button.addEventListener("click", () => {
      skyMode = button.dataset.skyMode;
      store.set("zerm-sky", skyMode);
      applySky();
    });
  });

  motionButton.addEventListener("click", () => {
    paused = !paused;
    store.set("zerm-motion", paused ? "paused" : "playing");
    applyMotion();
  });

  reducedMotion.addEventListener("change", () => {
    paused = reducedMotion.matches || store.get("zerm-motion") === "paused";
    applyMotion();
  });
  document.addEventListener("visibilitychange", applyMotion);
  new ResizeObserver(draw).observe(canvas);
  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    applyMotion();
  }).observe(hero);

  applySky();
  applyMotion();

  fetch("./river/scene.json")
    .then((response) => {
      if (!response.ok) throw new Error(`scene.json ${response.status}`);
      return response.json();
    })
    .then((data) => {
      scene = data;
      applyMotion();
    })
    // The still artwork stands on its own without the overlay.
    .catch((error) => {
      motionButton.hidden = true;
      console.warn("River animation unavailable:", error);
    });
})();
