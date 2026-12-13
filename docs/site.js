(() => {
  const REPO = "arcusis/Zerm";

  // Match any DMG that contains "aarch64" or "arm64"
  function assetForArm(assets) {
    return assets.find((a) => /aarch64|arm64/i.test(a.name) && /\.dmg$/i.test(a.name));
  }

  // Match any DMG that contains "x64", "x86_64", or "amd64"
  function assetForIntel(assets) {
    return assets.find((a) => /x64|x86_64|amd64/i.test(a.name) && /\.dmg$/i.test(a.name));
  }

  // The plain macOS archive, for people who would rather not mount a disk image
  function assetForZip(assets) {
    return assets.find((a) => /\.zip$/i.test(a.name) && /mac/i.test(a.name));
  }

  function assetFor(platform, assets) {
    if (platform === "mac-arm") return assetForArm(assets);
    if (platform === "mac-x86") return assetForIntel(assets);
    if (platform === "mac-zip") return assetForZip(assets);
    return null;
  }

  // Best guess at chip based on user-agent.
  // Returns "mac-arm", "mac-x86", or "mac" (unknown).
  function detectOsKey() {
    const ua = navigator.userAgent || "";
    const platform = (navigator.platform || "").toLowerCase();
    if (!/mac/i.test(platform) && !/mac/i.test(ua)) return "unknown";
    // Rough heuristics: modern Macs on macOS 11+ report arm in some UAs;
    // also check for known Apple Silicon indicators.
    if (/arm|aarch64/i.test(ua) || /M[0-9]/i.test(navigator.userAgent)) return "mac-arm";
    // UserAgent alone is unreliable for chip detection; default to arm
    // since the majority of active Macs sold since late 2020 are Apple Silicon.
    return "mac-arm";
  }

  // Only HTTPS release downloads of this repository may become a link target.
  function isReleaseUrl(value) {
    const prefix = `https://github.com/${REPO}/releases/download/`;
    if (typeof value !== "string" || !value.startsWith(prefix)) return false;
    // Parsing resolves "..", so compare against the normalised form too.
    return new URL(value).href === value && /^[^/?#]+\/[^/?#]+$/.test(value.slice(prefix.length));
  }

  function formatSize(bytes) {
    if (!bytes) return "";
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }

  async function latestPublishedRelease() {
    const resp = await fetch(`https://api.github.com/repos/${REPO}/releases?per_page=10`, {
      headers: { Accept: "application/vnd.github+json" },
    });
    if (!resp.ok) throw new Error(`GitHub ${resp.status}`);
    const releases = await resp.json();
    if (!Array.isArray(releases)) return null;
    return releases.find((r) => !r.draft && !r.prerelease) || null;
  }

  async function hydrateDownloads() {
    const cards = document.querySelectorAll("a.download-card[data-platform]");
    const primary = document.getElementById("primary-download");
    if (!primary && !cards.length) return;
    const primaryLabel = primary?.querySelector(".btn-label");
    const primarySub = document.getElementById("primary-download-sub");
    const tagEls = [
      document.getElementById("release-tag"),
      document.getElementById("release-tag-2"),
    ].filter(Boolean);

    try {
      const release = await latestPublishedRelease();
      if (!release) throw new Error("No published release");

      const assets = (Array.isArray(release.assets) ? release.assets : []).filter((asset) =>
        isReleaseUrl(asset?.browser_download_url)
      );
      const tag = release.tag_name || "";

      tagEls.forEach((el) => { el.textContent = tag || "latest"; });

      // Update each download card to point directly at the asset
      cards.forEach((card) => {
        const platform = card.getAttribute("data-platform");
        const asset = assetFor(platform, assets);

        // No build for this platform in the current release — say so rather
        // than leaving the card pointing at an anchor that goes nowhere.
        if (!asset?.browser_download_url) {
          card.classList.add("unavailable");
          card.href = `https://github.com/${REPO}/releases`;
          const hint = card.querySelector("small");
          if (hint) hint.textContent = "Not in this release · see all releases";
          return;
        }

        card.href = asset.browser_download_url;
        const hint = card.querySelector("small");
        const size = formatSize(asset.size);
        if (hint && size && !hint.dataset.originalText) {
          hint.dataset.originalText = hint.textContent || "";
          hint.textContent = `${hint.dataset.originalText} · ${size}`;
        }
      });

      // Primary CTA: detect chip, pick asset, download directly
      const osKey = detectOsKey();
      const primaryAsset = assetFor(osKey, assets) ?? assetForArm(assets) ?? assetForIntel(assets);

      if (primary && primaryAsset?.browser_download_url) {
        primary.href = primaryAsset.browser_download_url;
        if (primaryLabel) {
          primaryLabel.textContent = "Download for macOS";
        }
        if (primarySub) {
          const size = formatSize(primaryAsset.size).replace(" ", "\u00a0");
          const arch = /aarch64|arm64/i.test(primaryAsset.name) ? "Apple Silicon" : "Intel";
          primarySub.textContent = [tag, arch, size]
            .filter(Boolean)
            .join(" · ");
        }
      } else if (primary) {
        // No asset found for this platform — keep the button but make it clear
        if (primaryLabel) primaryLabel.textContent = "View release on GitHub";
        if (primarySub) primarySub.textContent = tag || "see GitHub";
        primary.href = tag
          ? `https://github.com/${REPO}/releases/tag/${encodeURIComponent(tag)}`
          : `https://github.com/${REPO}/releases/latest`;
      }

    } catch (err) {
      console.warn("Could not hydrate GitHub release assets:", err);
      // The markup already carries the last known release; leave it in place.
    }
  }

  const year = document.getElementById("year");
  if (year) year.textContent = new Date().getFullYear();

  // The home page header is transparent over the sky until the page moves.
  function initTopbar() {
    const topbar = document.querySelector(".home-page .topbar");
    if (!topbar) return;
    const update = () => topbar.classList.toggle("scrolled", window.scrollY > 16);
    window.addEventListener("scroll", update, { passive: true });
    update();
  }

  // Without JavaScript the full list of links remains available.
  function initNavigation() {
    const nav = document.querySelector(".topbar-nav");
    if (!nav) return;
    const header = nav.closest(".topbar");
    const github = header.querySelector(".ghost-link");
    if (github) {
      const mobileLink = github.cloneNode(true);
      mobileLink.className = "compact-source";
      nav.append(mobileLink);
    }
    // Text enlargement can wrap the header. Keep anchors and the hero below it.
    new ResizeObserver(([entry]) => {
      document.documentElement.style.setProperty("--header-height", Math.ceil(entry.contentRect.height) + "px");
    }).observe(header);
    const compact = window.matchMedia("(max-width: 1000px)");
    const toggle = document.createElement("button");
    toggle.className = "menu-toggle";
    toggle.type = "button";
    toggle.textContent = "Menu";
    nav.id = "primary-links";
    toggle.setAttribute("aria-controls", nav.id);
    nav.before(toggle);

    function setOpen(open) {
      toggle.hidden = !compact.matches;
      nav.hidden = compact.matches && !open;
      toggle.setAttribute("aria-expanded", String(open));
      header.classList.toggle("menu-open", compact.matches && open);
    }

    toggle.addEventListener("click", () => setOpen(nav.hidden));
    nav.addEventListener("click", (event) => {
      if (event.target.closest("a")) setOpen(false);
    });
    header.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && compact.matches && !nav.hidden) {
        setOpen(false);
        toggle.focus();
      }
    });
    for (const event of ["focusin", "pointerdown"]) {
      document.addEventListener(event, (e) => {
        if (!nav.hidden && !header.contains(e.target)) setOpen(false);
      });
    }
    compact.addEventListener("change", () => {
      const moveFocus = compact.matches && nav.contains(document.activeElement);
      setOpen(false);
      if (moveFocus) toggle.focus();
    });
    setOpen(false);
  }

  function init() {
    initNavigation();
    initTopbar();
    hydrateDownloads();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
