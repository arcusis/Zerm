// A simulated dictation and read-aloud loop. Fixed text, no microphone, no audio.
(() => {
  const panel = document.getElementById("panel-dictate");
  if (!panel) return;

  const byId = (id) => document.getElementById(id);
  const talk = byId("demo-talk");
  const status = byId("demo-status");
  const output = byId("demo-text");
  const timer = byId("demo-time");
  const filler = byId("demo-filler");

  const SPOKEN = "um, ship the release notes before standup and, uh, mention the new read-aloud shortcut";
  const CLEANED = "Ship the release notes before standup and mention the new read-aloud shortcut.";
  const HOLD_MS = 500;
  const CANCEL_WINDOW_MS = 1500;

  let interval = 0;
  let startedAt = 0;
  let pressedAt = 0;
  let escapeAt = 0;
  let app = "Editor";

  const recording = () => interval !== 0;

  function showTime(ms) {
    timer.textContent = `00:${String(Math.floor(ms / 1000)).padStart(2, "0")}`;
  }

  function heardSoFar() {
    const words = SPOKEN.split(" ");
    return words.slice(0, Math.floor((Date.now() - startedAt) / 220)).join(" ");
  }

  function start() {
    if (recording()) return;
    showTime(0);
    startedAt = Date.now();
    panel.classList.add("recording");
    talk.textContent = "Stop and paste";
    status.textContent = "Playing sample dictation…";
    output.textContent = "";
    interval = window.setInterval(() => {
      const elapsed = Date.now() - startedAt;
      showTime(Math.min(elapsed, 59000));
      output.textContent = heardSoFar();
      // The sentence ran out: behave like auto-stop on silence.
      if (elapsed > SPOKEN.split(" ").length * 220 + 2500) finish();
    }, 120);
  }

  function reset() {
    window.clearInterval(interval);
    interval = 0;
    escapeAt = 0;
    panel.classList.remove("recording");
    talk.textContent = "Start dictating";
  }

  function finish() {
    if (!recording()) return;
    reset();
    output.textContent = filler.checked ? CLEANED : `${SPOKEN.charAt(0).toUpperCase()}${SPOKEN.slice(1)}.`;
    status.textContent = `Preview inserted in ${app}.`;
  }

  function cancel() {
    reset();
    output.textContent = "";
    showTime(0);
    status.textContent = "Sample discarded.";
  }

  talk.addEventListener("pointerdown", (event) => {
    if (event.button !== 0) return;
    talk.setPointerCapture(event.pointerId);
    // macOS browsers do not focus a clicked button, and Escape needs focus here.
    talk.focus();
    if (recording()) return finish();
    pressedAt = Date.now();
    start();
  });

  const release = () => {
    if (pressedAt && Date.now() - pressedAt > HOLD_MS) finish();
    pressedAt = 0;
  };
  talk.addEventListener("pointerup", release);
  talk.addEventListener("pointercancel", () => {
    pressedAt = 0;
    if (recording()) cancel();
  });

  // Keyboard and assistive technology activate with a plain click (detail 0).
  talk.addEventListener("click", (event) => {
    if (event.detail !== 0) return;
    if (recording()) finish();
    else start();
  });

  panel.addEventListener("keydown", (event) => {
    if (event.key !== "Escape" || !recording()) return;
    if (Date.now() - escapeAt < CANCEL_WINDOW_MS) return cancel();
    escapeAt = Date.now();
    status.textContent = "Press Escape again to discard.";
  });

  const appButtons = [...document.querySelectorAll("[data-app]")];
  appButtons.forEach((button) => {
    button.addEventListener("click", () => {
      app = button.dataset.app;
      appButtons.forEach((other) => other.setAttribute("aria-pressed", String(other === button)));
      output.textContent = "";
      if (!recording()) status.textContent = `Cursor is in ${app}.`;
    });
  });

  // ---------- Read aloud ----------

  const SMART = "See section four point two — the ingest endpoint returns a two oh two, accepted.";
  const RAW = "See §4.2 — the POST /v1/ingest endpoint returns 202 Accepted";

  const spoken = byId("demo-spoken");
  const read = byId("demo-read");
  const smart = byId("demo-smart");
  const readStatus = byId("read-status");
  let reader = 0;

  function stopReading(message) {
    window.clearInterval(reader);
    reader = 0;
    read.textContent = "Read selection";
    spoken.querySelectorAll(".speaking").forEach((word) => word.classList.remove("speaking"));
    if (message) readStatus.textContent = message;
  }

  function renderSpoken() {
    const words = (smart.checked ? SMART : RAW).split(" ").map((word) => {
      const span = document.createElement("span");
      span.textContent = word;
      return span;
    });
    spoken.replaceChildren(...words.flatMap((span) => [span, " "]));
  }

  read.addEventListener("click", () => {
    if (reader) return stopReading("Stopped.");
    const words = [...spoken.querySelectorAll("span")];
    let index = 0;
    read.textContent = "Stop";
    readStatus.textContent = "Reading…";
    const step = () => {
      words[index - 1]?.classList.remove("speaking");
      if (index >= words.length) return stopReading("Finished.");
      words[index].classList.add("speaking");
      index += 1;
    };
    step();
    reader = window.setInterval(step, 260);
  });

  smart.addEventListener("change", () => {
    stopReading("Highlighting only. This preview plays no audio.");
    renderSpoken();
  });

  // ---------- Tabs ----------

  const tabs = [byId("tab-dictate"), byId("tab-read")];
  const apps = document.querySelector(".demo-apps");

  function select(tab) {
    tabs.forEach((other) => {
      const active = other === tab;
      other.setAttribute("aria-selected", String(active));
      other.tabIndex = active ? 0 : -1;
      byId(other.getAttribute("aria-controls")).hidden = !active;
    });
    apps.hidden = tab !== tabs[0];
    if (tab === tabs[0]) stopReading();
    else if (recording()) cancel();
  }

  tabs.forEach((tab, index) => {
    tab.addEventListener("click", () => select(tab));
    tab.addEventListener("keydown", (event) => {
      if (!["Home", "End", "ArrowLeft", "ArrowRight"].includes(event.key)) return;
      event.preventDefault();
      const next = tabs[event.key === "Home" ? 0 : event.key === "End" ? tabs.length - 1 : (index + 1) % tabs.length];
      select(next);
      next.focus();
    });
  });

  renderSpoken();
})();
