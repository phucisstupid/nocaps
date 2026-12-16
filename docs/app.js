/**
 * NoCaps interactive client-side module.
 * Zero dependencies, progressive enhancement, faithful KeyBehavior state machine.
 */

export const HOLD_DELAY_MS = 180;

const THEME_STORAGE_KEY = 'nocaps-theme';
const COPY_FEEDBACK_MS = 1800;
const CHORD_PULSE_MS = 360;
const MAX_LOG_ENTRIES = 6;

/**
 * Mirrors Sources/KeyBehavior.swift:
 * - holdDelay = 180 ms
 * - press() starts pending window on the first active press
 * - promote() transitions pending -> holding Control immediately (zero wait)
 * - release() emits 'escape' if released while pending under 180 ms,
 *   'controlTap' if released while pending at/after 180 ms,
 *   or 'controlUp' if already promoted to Control
 * - reset() returns 'controlUp' if holding Control and clears all state
 */
export class KeyBehavior {
  static HOLD_DELAY_MS = HOLD_DELAY_MS;

  #pressedCount = 0;
  #pending = false;
  #pendingSinceMs = 0;

  get isPressed() {
    return this.#pressedCount > 0;
  }

  get isPending() {
    return this.#pending;
  }

  get isHoldingControl() {
    return this.#pressedCount > 0 && !this.#pending;
  }

  get pendingSinceMs() {
    return this.#pendingSinceMs;
  }

  press(timeMs) {
    if (this.#pressedCount >= 0x7fffffff) return false;
    this.#pressedCount += 1;
    if (this.#pressedCount !== 1) return false;
    this.#pending = true;
    this.#pendingSinceMs = sanitizeTimestamp(timeMs);
    return true;
  }

  promote() {
    if (!this.#pending) return 'none';
    this.#pending = false;
    return 'controlDown';
  }

  release(timeMs) {
    if (this.#pressedCount <= 0) return 'none';
    this.#pressedCount -= 1;
    if (this.#pressedCount !== 0) return 'none';
    if (!this.#pending) return 'controlUp';
    this.#pending = false;
    const now = sanitizeTimestamp(timeMs);
    return now > this.#pendingSinceMs && now - this.#pendingSinceMs >= HOLD_DELAY_MS
      ? 'controlTap'
      : 'escape';
  }

  reset() {
    const action = this.isHoldingControl ? 'controlUp' : 'none';
    this.#pressedCount = 0;
    this.#pending = false;
    this.#pendingSinceMs = 0;
    return action;
  }
}

function sanitizeTimestamp(timeMs) {
  return Number.isFinite(timeMs) && timeMs > 0 ? timeMs : 0;
}

function isMacPlatform() {
  const platform =
    navigator.userAgentData?.platform ||
    navigator.platform ||
    navigator.userAgent ||
    '';
  return /mac|iphone|ipad|ipod/i.test(platform);
}

function detectDefaultOS() {
  const platform =
    navigator.userAgentData?.platform ||
    navigator.platform ||
    navigator.userAgent ||
    '';
  if (/win/i.test(platform) && !/mac|darwin/i.test(platform)) {
    return 'windows';
  }
  return 'macos';
}

/* -------------------------------------------------------------------------- */
/* Theme Toggle ([data-theme-toggle])                                         */
/* -------------------------------------------------------------------------- */

function initThemeToggle() {
  const root = document.documentElement;
  const toggles = [...document.querySelectorAll('[data-theme-toggle]')];
  const colorSchemeMeta = document.querySelector('meta[name="color-scheme"]');
  const darkMedia = window.matchMedia('(prefers-color-scheme: dark)');

  function readStoredTheme() {
    try {
      const value = window.localStorage.getItem(THEME_STORAGE_KEY);
      if (value === 'dark' || value === 'light' || value === 'auto') {
        return value;
      }
    } catch {
      // Storage unavailable (e.g. private browsing or blocked storage).
    }
    return 'auto';
  }

  function writeStoredTheme(value) {
    try {
      if (value === 'auto') {
        window.localStorage.removeItem(THEME_STORAGE_KEY);
      } else {
        window.localStorage.setItem(THEME_STORAGE_KEY, value);
      }
    } catch {
      // Theme still applies in-memory when persistence is unavailable.
    }
  }

  function getSystemTheme() {
    return darkMedia.matches ? 'dark' : 'light';
  }

  function resolveTheme(pref) {
    return pref === 'dark' || pref === 'light' ? pref : getSystemTheme();
  }

  let currentPref = readStoredTheme();
  // Respect server/inline initial data-theme when storage is empty or blocked.
  if (
    currentPref === 'auto' &&
    (root.dataset.theme === 'dark' || root.dataset.theme === 'light')
  ) {
    currentPref = root.dataset.theme;
  }

  function applyTheme(pref, { persist = false } = {}) {
    currentPref = pref === 'dark' || pref === 'light' ? pref : 'auto';
    const resolved = resolveTheme(currentPref);
    const nextScheme = resolved === 'dark' ? 'light' : 'dark';

    root.dataset.theme = currentPref;
    if (colorSchemeMeta) {
      colorSchemeMeta.setAttribute(
        'content',
        currentPref === 'auto' ? 'light dark' : currentPref,
      );
    }

    if (persist) {
      writeStoredTheme(currentPref);
    }

    for (const toggle of toggles) {
      const resolvedLabel = resolved === 'dark' ? 'Dark' : 'Light';
      toggle.dataset.resolvedTheme = resolved;
      toggle.setAttribute(
        'aria-label',
        `${resolvedLabel} theme — switch to ${nextScheme}`,
      );

      const labelEl = toggle.querySelector('[data-theme-label]');
      if (labelEl) {
        labelEl.textContent = resolvedLabel;
      }
    }
  }

  applyTheme(currentPref);

  for (const toggle of toggles) {
    toggle.addEventListener('click', () => {
      const resolved = resolveTheme(currentPref);
      const target = resolved === 'dark' ? 'light' : 'dark';
      const nextPref = target === getSystemTheme() ? 'auto' : target;
      applyTheme(nextPref, { persist: true });
    });
  }

  // Follow OS changes only while in 'auto'; never erase an explicit user pin.
  darkMedia.addEventListener('change', () => {
    if (currentPref === 'auto') {
      applyTheme('auto');
    }
  });

  window.addEventListener('storage', (event) => {
    if (event.key === THEME_STORAGE_KEY || event.key === null) {
      applyTheme(readStoredTheme());
    }
  });
}

/* -------------------------------------------------------------------------- */
/* Accessible OS Install Tabs ([data-os-tabs])                                */
/* -------------------------------------------------------------------------- */

function getOSFromHash(hash) {
  const normalized = (hash || '').replace(/^#/, '').trim().toLowerCase();
  if (
    normalized === 'macos' ||
    normalized === 'install-macos' ||
    normalized === 'panel-macos'
  ) {
    return 'macos';
  }
  if (
    normalized === 'windows' ||
    normalized === 'install-windows' ||
    normalized === 'panel-windows'
  ) {
    return 'windows';
  }
  return null;
}

function initOSTabs() {
  const containers = [...document.querySelectorAll('[data-os-tabs]')];
  if (containers.length === 0) return;

  const controllers = [];

  function isElementHiddenByPanel(element) {
    if (!element) return false;
    const panel = element.closest?.('[role="tabpanel"][data-os-panel]');
    return Boolean(panel ? panel.hidden : element.hidden);
  }

  function resolveHashTarget(hash) {
    const rawId = (hash || '').replace(/^#/, '').trim();
    const target = rawId ? document.getElementById(rawId) : null;
    return { rawId, target };
  }

  function getOSForHash(hash, target) {
    return (
      getOSFromHash(hash) ||
      target?.closest?.('[role="tabpanel"][data-os-panel]')?.dataset.osPanel ||
      null
    );
  }

  function isNativelyFocusable(element) {
    const tag = element.tagName?.toUpperCase();
    if (tag === 'A' || tag === 'AREA') return element.hasAttribute('href');
    return (
      tag === 'BUTTON' ||
      tag === 'INPUT' ||
      tag === 'SELECT' ||
      tag === 'TEXTAREA' ||
      tag === 'SUMMARY' ||
      tag === 'IFRAME'
    );
  }

  function focusHashTarget(element) {
    if (!element || typeof element.focus !== 'function') return;
    if (!element.hasAttribute('tabindex') && !isNativelyFocusable(element)) {
      element.setAttribute('tabindex', '-1');
      element.addEventListener(
        'blur',
        () => {
          if (element.getAttribute('tabindex') === '-1') {
            element.removeAttribute('tabindex');
          }
        },
        { once: true },
      );
    }
    try {
      element.focus({ preventScroll: true });
    } catch {
      element.focus();
    }
  }

  function scrollHashTarget(element, { smooth = false } = {}) {
    if (!element || typeof element.scrollIntoView !== 'function') return;
    const behavior =
      smooth && !window.matchMedia('(prefers-reduced-motion: reduce)').matches
        ? 'smooth'
        : 'auto';
    element.scrollIntoView({ behavior });
  }

  const initialHash = window.location.hash;
  const { rawId: initialRawId, target: initialTarget } =
    resolveHashTarget(initialHash);
  const initialHashOS = getOSForHash(initialHash, initialTarget);
  const initialTargetWasHidden = isElementHiddenByPanel(initialTarget);

  for (const container of containers) {
    const tabs = [...container.querySelectorAll('[role="tab"][data-os-tab]')];
    const panels = [...container.querySelectorAll('[role="tabpanel"][data-os-panel]')];
    if (tabs.length === 0 || panels.length === 0) continue;

    const tablist = tabs[0].closest('[role="tablist"]') || container;
    const usesUntilFound = panels.some(
      (panel) => panel.getAttribute('hidden') === 'until-found',
    );

    function setPanelHidden(panel, hidden) {
      if (!hidden) {
        panel.hidden = false;
      } else if (usesUntilFound) {
        panel.hidden = 'until-found';
      } else {
        panel.hidden = true;
      }
    }

    function selectOS(os, { focus = false, scrollTab = false } = {}) {
      const targetTab = tabs.find((tab) => tab.dataset.osTab === os) || tabs[0];
      const activeOS = targetTab.dataset.osTab;

      for (const tab of tabs) {
        const selected = tab === targetTab;
        tab.setAttribute('aria-selected', String(selected));
        tab.tabIndex = selected ? 0 : -1;
      }

      for (const panel of panels) {
        const selected = panel.dataset.osPanel === activeOS;
        setPanelHidden(panel, !selected);
      }

      if (focus) {
        targetTab.focus();
      }
      if (scrollTab && typeof targetTab.scrollIntoView === 'function') {
        targetTab.scrollIntoView({ block: 'nearest', inline: 'nearest' });
      }
    }

    for (const tab of tabs) {
      tab.addEventListener('click', () => {
        selectOS(tab.dataset.osTab, { scrollTab: true });
      });
    }

    tablist.addEventListener('keydown', (event) => {
      const currentTab = event.target.closest?.('[role="tab"][data-os-tab]');
      if (!currentTab || !tabs.includes(currentTab)) return;

      const currentIndex = tabs.indexOf(currentTab);
      const isRTL = window.getComputedStyle(tablist).direction === 'rtl';
      let nextIndex = -1;

      switch (event.key) {
        case 'ArrowRight':
          nextIndex = (currentIndex + (isRTL ? -1 : 1) + tabs.length) % tabs.length;
          break;
        case 'ArrowLeft':
          nextIndex = (currentIndex + (isRTL ? 1 : -1) + tabs.length) % tabs.length;
          break;
        case 'Home':
          nextIndex = 0;
          break;
        case 'End':
          nextIndex = tabs.length - 1;
          break;
        default:
          return;
      }

      event.preventDefault();
      selectOS(tabs[nextIndex].dataset.osTab, { focus: true, scrollTab: true });
    });

    // Keep tabs in sync when browser Find-in-Page reveals a hidden="until-found" panel.
    for (const panel of panels) {
      panel.addEventListener('beforematch', () => {
        selectOS(panel.dataset.osPanel, { scrollTab: true });
      });
    }

    const initialOS = initialHashOS || detectDefaultOS();
    selectOS(initialOS);
    controllers.push({ container, selectOS });
  }

  function applyHashSelection(
    hash,
    { scroll = false, forceScroll = false, focusTarget = false } = {},
  ) {
    const { rawId, target } = resolveHashTarget(hash);
    const os = getOSForHash(hash, target);
    if (!os) return false;

    const wasHidden = isElementHiddenByPanel(target);

    for (const { selectOS } of controllers) {
      selectOS(os);
    }

    let resolvedTarget = null;
    if (rawId) {
      if (target) {
        if (!isElementHiddenByPanel(target)) {
          resolvedTarget = target;
        }
      } else {
        resolvedTarget =
          document.getElementById('install') || controllers[0]?.container || null;
      }
    }

    if (focusTarget && resolvedTarget) {
      focusHashTarget(resolvedTarget);
    }

    if (scroll && resolvedTarget) {
      if (!target || forceScroll || wasHidden) {
        scrollHashTarget(resolvedTarget, { smooth: true });
      }
    }
    return true;
  }

  window.addEventListener('hashchange', () => {
    applyHashSelection(window.location.hash, { scroll: true });
  });

  if (initialHashOS && initialRawId) {
    if (initialTarget) {
      if (initialTargetWasHidden && !isElementHiddenByPanel(initialTarget)) {
        scrollHashTarget(initialTarget, { smooth: false });
      }
    } else {
      const fallbackTarget =
        document.getElementById('install') || controllers[0]?.container;
      scrollHashTarget(fallbackTarget, { smooth: false });
    }
  }

  document.addEventListener('click', (event) => {
    if (
      event.defaultPrevented ||
      event.button !== 0 ||
      event.metaKey ||
      event.ctrlKey ||
      event.shiftKey ||
      event.altKey
    ) {
      return;
    }
    const link = event.target.closest?.('a[href^="#"]');
    if (!link) return;
    const href = link.getAttribute('href');
    const { rawId, target } = resolveHashTarget(href);
    if (!rawId || !getOSForHash(href, target)) return;

    event.preventDefault();
    applyHashSelection(href, { scroll: true, forceScroll: true, focusTarget: true });

    const nextHash = `#${rawId}`;
    if (
      window.location.hash !== nextHash &&
      window.history &&
      typeof window.history.pushState === 'function'
    ) {
      try {
        window.history.pushState(null, '', nextHash);
      } catch {
        // Ignore History API errors on restricted origins; scrolling already succeeded.
      }
    }
  });
}

/* -------------------------------------------------------------------------- */
/* Copy-to-Clipboard ([data-copy-text])                                       */
/* -------------------------------------------------------------------------- */

function legacyCopyText(text) {
  const previousFocus = document.activeElement;
  const field = document.createElement('textarea');
  field.value = text;
  field.setAttribute('readonly', '');
  field.setAttribute('aria-hidden', 'true');
  field.tabIndex = -1;
  field.style.cssText =
    'position:fixed;inset-block-start:0;inset-inline-start:0;opacity:0;pointer-events:none';
  document.body.append(field);
  field.select();
  field.setSelectionRange(0, field.value.length);

  try {
    return document.execCommand('copy');
  } catch {
    return false;
  } finally {
    field.remove();
    if (previousFocus && typeof previousFocus.focus === 'function') {
      previousFocus.focus({ preventScroll: true });
    }
  }
}

async function copyStringToClipboard(text) {
  if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch {
      // Fall through to synchronous fallback when clipboard API is blocked.
    }
  }
  return legacyCopyText(text);
}

function initCopyButtons() {
  const states = new WeakMap();
  let lastAnnouncement = '';

  function ensureLiveRegion() {
    let region = document.querySelector('[data-copy-live]');
    if (region) return region;
    region = document.createElement('span');
    region.dataset.copyLive = '';
    region.setAttribute('role', 'status');
    region.setAttribute('aria-live', 'polite');
    region.setAttribute('aria-atomic', 'true');
    region.style.cssText =
      'position:absolute;clip-path:inset(50%);overflow:hidden;width:1px;height:1px;margin:-1px;padding:0;border:0;white-space:nowrap';
    document.body.append(region);
    return region;
  }

  function announce(message) {
    const region = ensureLiveRegion();
    // Append NBSP when repeating the exact string so VoiceOver announces it again.
    let nextMessage = message;
    if (nextMessage === lastAnnouncement) {
      nextMessage += '\u00A0';
    }
    lastAnnouncement = nextMessage;
    region.textContent = '';
    window.requestAnimationFrame(() => {
      region.textContent = nextMessage;
    });
  }

  document.addEventListener('click', async (event) => {
    const button = event.target.closest?.('[data-copy-text]');
    if (!button || event.defaultPrevented) return;

    const text = button.dataset.copyText;
    if (!text) return;

    let state = states.get(button);
    const labelEl = button.querySelector('[data-copy-label]');
    if (!state) {
      state = {
        timer: 0,
        originalLabel: labelEl ? labelEl.textContent : null,
        originalAriaLabel: button.getAttribute('aria-label'),
      };
      states.set(button, state);
    }

    const ok = await copyStringToClipboard(text);

    window.clearTimeout(state.timer);
    delete button.dataset.copied;
    delete button.dataset.failed;
    // Trigger reflow so CSS confirmation animations restart cleanly on rapid clicks.
    void button.offsetWidth;

    if (ok) {
      button.dataset.copied = 'true';
      if (labelEl) {
        labelEl.textContent = 'Copied';
      }
      if (state.originalAriaLabel !== null) {
        button.setAttribute('aria-label', 'Copied');
      }
      announce('Copied to clipboard');
    } else {
      button.dataset.failed = 'true';
      if (labelEl) {
        labelEl.textContent = 'Copy failed';
      }
      if (state.originalAriaLabel !== null) {
        button.setAttribute('aria-label', 'Copy failed');
      }
      announce('Copy failed');
    }

    state.timer = window.setTimeout(() => {
      delete button.dataset.copied;
      delete button.dataset.failed;
      if (labelEl && state.originalLabel !== null) {
        labelEl.textContent = state.originalLabel;
      }
      if (state.originalAriaLabel !== null) {
        button.setAttribute('aria-label', state.originalAriaLabel);
      }
      state.timer = 0;
    }, COPY_FEEDBACK_MS);
  });
}

/* -------------------------------------------------------------------------- */
/* Interactive Caps Lock Simulator ([data-simulator])                         */
/* -------------------------------------------------------------------------- */

function normalizeCompanionKey(event) {
  if (!event) return null;

  // Prefer physical key code for letters and '[' so Shift-held chords still map cleanly.
  if (typeof event.code === 'string') {
    if (event.code === 'BracketLeft') return '[';
    if (event.code === 'BracketRight') return ']';
    const letterMatch = /^Key([A-Z])$/.exec(event.code);
    if (letterMatch) return letterMatch[1].toLowerCase();
    const digitMatch = /^Digit([0-9])$/.exec(event.code);
    if (digitMatch) return digitMatch[1];
  }

  if (typeof event.key === 'string' && event.key.length === 1 && !/\s/.test(event.key)) {
    return event.key.toLowerCase();
  }

  return null;
}

function formatChordDisplay(key) {
  return key.length === 1 && /[a-z]/i.test(key) ? key.toUpperCase() : key;
}

function initSimulator() {
  const simulator = document.querySelector('[data-simulator]');
  if (!simulator) return;

  const capslockBtn = simulator.querySelector('[data-sim-capslock]');
  const chordButtons = [...simulator.querySelectorAll('[data-sim-chord]')];
  const demoButtons = [...simulator.querySelectorAll('[data-sim-demo]')];
  const stateEl = simulator.querySelector('[data-sim-state]');
  const timerEl = simulator.querySelector('[data-sim-timer]');
  const progressEl = simulator.querySelector('[data-sim-progress]');
  const outputEl = simulator.querySelector('[data-sim-output]');
  const logEl = simulator.querySelector('[data-sim-log]');
  const clearBtn = simulator.querySelector('[data-sim-clear]');

  if (!capslockBtn) return;

  const initialStateText = stateEl?.textContent?.trim() || 'Ready';
  const initialOutputText = outputEl?.textContent?.trim() || 'Ready';
  const emptyLogTemplate =
    logEl?.querySelector('[data-sim-empty]')?.cloneNode(true) || null;

  const reducedMotionMedia = window.matchMedia('(prefers-reduced-motion: reduce)');
  const onMac = isMacPlatform();

  const behavior = new KeyBehavior();

  let pressStartMs = 0;
  let holdTimerId = 0;
  let macCapsHintTimerId = 0;
  let rafId = 0;
  let hadChordDuringPress = false;
  let lastChordDisplay = '';
  let lastChordStateText = '';

  let activePointerId = null;
  let activeKeyboardHoldCode = null;
  let suppressNextCapslockClick = false;
  let clearClickSuppressTimerId = 0;

  let activeDemoRunId = 0;
  let demoRunning = false;
  let demoTimers = [];
  let demoRafId = 0;

  function isLivePressed() {
    return behavior.isPressed && !demoRunning;
  }

  function clearClickSuppressTimer() {
    if (clearClickSuppressTimerId) {
      window.clearTimeout(clearClickSuppressTimerId);
      clearClickSuppressTimerId = 0;
    }
  }

  const chordPulseTimers = new WeakMap();
  const suppressedChordClicks = new WeakMap();
  const logEntries = [];

  const chordButtonByKey = new Map();
  for (const button of chordButtons) {
    const key = (button.dataset.simChord || '').toLowerCase();
    if (key) {
      chordButtonByKey.set(key, button);
    }
  }

  function setProgress(ratio) {
    const clamped = Math.max(0, Math.min(1, Number.isFinite(ratio) ? ratio : 0));
    if (progressEl) {
      progressEl.style.setProperty('--progress', clamped.toFixed(3));
      if (progressEl.getAttribute('role') === 'progressbar') {
        progressEl.setAttribute(
          'aria-valuenow',
          String(Math.round(clamped * HOLD_DELAY_MS)),
        );
      }
    }
  }

  function setTimer(ms) {
    if (timerEl) {
      timerEl.textContent = `${Math.max(0, Math.round(ms))} ms`;
    }
  }

  function setReadout({ state, stateText, outputText }) {
    if (state !== undefined) {
      simulator.dataset.state = state;
    }
    if (stateText !== undefined && stateEl) {
      stateEl.textContent = stateText;
    }
    if (outputText !== undefined && outputEl) {
      outputEl.textContent = outputText;
    }
  }

  function setCapslockPressed(pressed) {
    const value = pressed ? 'true' : 'false';
    capslockBtn.dataset.pressed = value;
    capslockBtn.setAttribute('aria-pressed', value);
  }

  function clearChordClickSuppression(chordBtn) {
    const entry = suppressedChordClicks.get(chordBtn);
    if (!entry) return;
    if (entry.timerId) {
      window.clearTimeout(entry.timerId);
    }
    entry.controller?.abort();
    suppressedChordClicks.delete(chordBtn);
  }

  function clearAllChordClickSuppressions() {
    for (const button of chordButtons) {
      clearChordClickSuppression(button);
    }
  }

  function suppressChordClickUntilPointerEnds(chordBtn, pointerId) {
    clearChordClickSuppression(chordBtn);
    const controller = new AbortController();
    const entry = { timerId: 0, controller };
    suppressedChordClicks.set(chordBtn, entry);

    const scheduleClear = (event) => {
      if (event && event.pointerId !== pointerId) return;
      controller.abort();
      if (entry.timerId) {
        window.clearTimeout(entry.timerId);
      }
      entry.timerId = window.setTimeout(() => {
        if (suppressedChordClicks.get(chordBtn) === entry) {
          suppressedChordClicks.delete(chordBtn);
        }
      }, 50);
    };

    window.addEventListener('pointerup', scheduleClear, { signal: controller.signal });
    window.addEventListener('pointercancel', scheduleClear, { signal: controller.signal });
  }

  function clearAllChordPulses() {
    for (const button of chordButtons) {
      const timer = chordPulseTimers.get(button);
      if (timer) {
        window.clearTimeout(timer);
        chordPulseTimers.delete(button);
      }
      delete button.dataset.active;
    }
  }

  function pulseChordButton(key, durationMs = CHORD_PULSE_MS) {
    const button = chordButtonByKey.get(key.toLowerCase());
    if (!button) return;

    const existing = chordPulseTimers.get(button);
    if (existing) {
      window.clearTimeout(existing);
    }

    delete button.dataset.active;
    void button.offsetWidth;
    button.dataset.active = 'true';

    const timer = window.setTimeout(() => {
      delete button.dataset.active;
      chordPulseTimers.delete(button);
    }, durationMs);
    chordPulseTimers.set(button, timer);
  }

  function renderLog() {
    if (!logEl) return;

    if (logEntries.length === 0) {
      if (emptyLogTemplate) {
        logEl.replaceChildren(emptyLogTemplate.cloneNode(true));
      } else {
        logEl.replaceChildren();
      }
      return;
    }

    const nodes = logEntries.map((entry) => {
      const item = document.createElement('li');
      item.dataset.simKind = entry.kind;

      // Two flex children align cleanly with justify-content: space-between,
      // while the visually-hidden separator keeps screen-reader & textContent output natural.
      const actionSpan = document.createElement('span');
      actionSpan.className = 'sim-log-action';
      actionSpan.textContent = entry.action;

      const sepSpan = document.createElement('span');
      sepSpan.className = 'visually-hidden';
      sepSpan.textContent = ' · ';
      actionSpan.append(sepSpan);

      const detailSpan = document.createElement('span');
      detailSpan.className = 'sim-log-detail';
      detailSpan.textContent = entry.detail;

      item.append(actionSpan, detailSpan);
      return item;
    });

    logEl.replaceChildren(...nodes);
  }

  function appendLog(kind, action, detail) {
    logEntries.unshift({ kind, action, detail });
    if (logEntries.length > MAX_LOG_ENTRIES) {
      logEntries.length = MAX_LOG_ENTRIES;
    }
    renderLog();
  }

  function stopLiveTimers() {
    if (holdTimerId) {
      window.clearTimeout(holdTimerId);
      holdTimerId = 0;
    }
    if (macCapsHintTimerId) {
      window.clearTimeout(macCapsHintTimerId);
      macCapsHintTimerId = 0;
    }
    if (rafId) {
      window.cancelAnimationFrame(rafId);
      rafId = 0;
    }
  }

  function cancelDemo({ resetBehavior = true } = {}) {
    if (!demoRunning && demoTimers.length === 0 && demoRafId === 0) {
      return;
    }
    demoRunning = false;
    activeDemoRunId += 1;
    for (const id of demoTimers) {
      window.clearTimeout(id);
    }
    demoTimers = [];
    if (demoRafId) {
      window.cancelAnimationFrame(demoRafId);
      demoRafId = 0;
    }
    for (const btn of demoButtons) {
      delete btn.dataset.running;
    }
    if (resetBehavior) {
      stopLiveTimers();
      behavior.reset();
      hadChordDuringPress = false;
      lastChordDisplay = '';
      lastChordStateText = '';
      setCapslockPressed(false);
      clearAllChordPulses();
    }
  }

  function promoteFromHoldTimer() {
    if (!behavior.isPending) return;
    const action = behavior.promote();
    if (action !== 'controlDown') return;
    setProgress(1);
    setReadout({
      state: 'control',
      stateText: 'Control held',
      outputText: '⌃ Control',
    });
  }

  function tickElapsed() {
    if (!isLivePressed()) {
      rafId = 0;
      return;
    }

    const elapsed = Math.max(0, performance.now() - pressStartMs);

    if (behavior.isPending && elapsed >= HOLD_DELAY_MS) {
      setTimer(elapsed);
      promoteFromHoldTimer();
    } else if (behavior.isPending) {
      // Floor sub-threshold timing so neither readout nor progressbar shows 180 ms before promotion.
      const displayMs = Math.min(HOLD_DELAY_MS - 1, Math.floor(elapsed));
      setTimer(displayMs);
      setProgress(displayMs / HOLD_DELAY_MS);
    } else {
      setTimer(elapsed);
      setProgress(1);
    }

    rafId = window.requestAnimationFrame(tickElapsed);
  }

  function beginLivePress(source) {
    cancelDemo();
    const now = performance.now();
    const started = behavior.press(now);
    if (!started) return;

    pressStartMs = now;
    hadChordDuringPress = false;
    lastChordDisplay = '';
    lastChordStateText = '';

    setCapslockPressed(true);
    setTimer(0);
    setProgress(0);
    setReadout({
      state: 'pending',
      stateText: 'Pending',
      outputText: 'Pending…',
    });

    stopLiveTimers();
    holdTimerId = window.setTimeout(() => {
      holdTimerId = 0;
      promoteFromHoldTimer();
    }, HOLD_DELAY_MS);

    if (source === 'capslock' && onMac) {
      macCapsHintTimerId = window.setTimeout(() => {
        macCapsHintTimerId = 0;
        if (behavior.isHoldingControl && activeKeyboardHoldCode === 'CapsLock') {
          setReadout({
            stateText: 'Control held · tap Caps Lock again',
          });
        }
      }, 900);
    }

    rafId = window.requestAnimationFrame(tickElapsed);
  }

  function triggerLiveChord(rawKey) {
    if (!isLivePressed()) return;

    const key = String(rawKey || '').toLowerCase();
    if (!key) return;

    const now = performance.now();
    const rawElapsed = Math.max(0, now - pressStartMs);
    const wasPending = behavior.isPending;
    const elapsed = wasPending
      ? Math.min(HOLD_DELAY_MS - 1, Math.max(1, Math.floor(rawElapsed)))
      : Math.max(1, Math.round(rawElapsed));
    const displayKey = formatChordDisplay(key);

    if (wasPending) {
      if (holdTimerId) {
        window.clearTimeout(holdTimerId);
        holdTimerId = 0;
      }
      behavior.promote();
    }

    const chordStateText = wasPending ? 'Instant chord' : 'Control chord';
    hadChordDuringPress = true;
    lastChordDisplay = displayKey;
    lastChordStateText = chordStateText;

    pulseChordButton(key);
    setProgress(1);
    setTimer(elapsed);
    setReadout({
      state: 'chord',
      stateText: chordStateText,
      outputText: `⌃${displayKey}`,
    });

    appendLog(
      'chord',
      `⌃${displayKey}`,
      wasPending ? `instant chord at ${elapsed} ms` : `chord at ${elapsed} ms`,
    );
  }

  function endLivePress() {
    if (!isLivePressed()) return;

    stopLiveTimers();
    const now = performance.now();
    const rawElapsed = Math.max(0, now - pressStartMs);
    const action = behavior.release(now);

    setCapslockPressed(false);

    if (action === 'escape') {
      const elapsed = Math.min(HOLD_DELAY_MS - 1, Math.max(1, Math.floor(rawElapsed)));
      setTimer(elapsed);
      setProgress(Math.min(rawElapsed, HOLD_DELAY_MS - 1) / HOLD_DELAY_MS);
      setReadout({
        state: 'escape',
        stateText: 'Escape tapped',
        outputText: '⎋ Escape',
      });
      appendLog('escape', '⎋ Escape', `tapped ${elapsed} ms`);
    } else if (action === 'controlTap') {
      const elapsed = Math.max(HOLD_DELAY_MS, Math.round(rawElapsed));
      setTimer(elapsed);
      setProgress(1);
      setReadout({
        state: 'control',
        stateText: 'Held Control',
        outputText: '⌃ Control',
      });
      appendLog('control', '⌃ Control', `held ${elapsed} ms`);
    } else if (action === 'controlUp') {
      setProgress(1);
      if (hadChordDuringPress) {
        const elapsed = Math.max(1, Math.round(rawElapsed));
        setTimer(elapsed);
        setReadout({
          state: 'chord',
          stateText: lastChordStateText || 'Control chord',
          outputText: `⌃${lastChordDisplay}`,
        });
      } else {
        const elapsed = Math.max(HOLD_DELAY_MS, Math.round(rawElapsed));
        setTimer(elapsed);
        setReadout({
          state: 'control',
          stateText: 'Held Control',
          outputText: '⌃ Control',
        });
        appendLog('control', '⌃ Control', `held ${elapsed} ms`);
      }
    }

    hadChordDuringPress = false;
    lastChordStateText = '';
  }

  function safetyRelease(reason) {
    cancelDemo({ resetBehavior: false });
    stopLiveTimers();
    clearClickSuppressTimer();
    activePointerId = null;
    activeKeyboardHoldCode = null;
    suppressNextCapslockClick = false;
    setCapslockPressed(false);
    clearAllChordPulses();
    clearAllChordClickSuppressions();

    const action = behavior.reset();
    hadChordDuringPress = false;
    lastChordDisplay = '';
    lastChordStateText = '';

    if (action === 'controlUp') {
      setTimer(0);
      setProgress(0);
      setReadout({
        state: 'idle',
        stateText: initialStateText,
        outputText: initialOutputText,
      });
      if (reason) {
        appendLog('control', '⌃ Control', `released safely (${reason})`);
      }
    } else if (simulator.dataset.state === 'pending') {
      setTimer(0);
      setProgress(0);
      setReadout({
        state: 'idle',
        stateText: initialStateText,
        outputText: initialOutputText,
      });
    }
  }

  function resetToIdle({ clearLog = false } = {}) {
    cancelDemo();
    stopLiveTimers();
    clearClickSuppressTimer();
    activePointerId = null;
    activeKeyboardHoldCode = null;
    suppressNextCapslockClick = false;
    behavior.reset();
    hadChordDuringPress = false;
    lastChordDisplay = '';
    lastChordStateText = '';
    setCapslockPressed(false);
    clearAllChordPulses();
    clearAllChordClickSuppressions();
    setTimer(0);
    setProgress(0);
    setReadout({
      state: 'idle',
      stateText: initialStateText,
      outputText: initialOutputText,
    });

    if (clearLog) {
      logEntries.length = 0;
      renderLog();
    }
  }

  function scheduleDemoStep(runId, delayMs, fn) {
    const id = window.setTimeout(() => {
      if (runId !== activeDemoRunId) return;
      fn();
    }, delayMs);
    demoTimers.push(id);
  }

  function promoteDemoToControl(runId) {
    if (runId !== activeDemoRunId || !behavior.isPending) return false;
    if (behavior.promote() !== 'controlDown') return false;
    setProgress(1);
    setReadout({
      state: 'control',
      stateText: 'Control held',
      outputText: '⌃ Control',
    });
    return true;
  }

  function startDemoAnimation(runId, startPerfMs, durationMs, { freezeAtControl = false } = {}) {
    function step() {
      if (runId !== activeDemoRunId) {
        demoRafId = 0;
        return;
      }
      const elapsed = Math.min(durationMs, Math.max(0, performance.now() - startPerfMs));
      if (freezeAtControl && behavior.isPending && elapsed >= HOLD_DELAY_MS) {
        setTimer(elapsed);
        promoteDemoToControl(runId);
      } else if (freezeAtControl && behavior.isPending) {
        // Mirror tickElapsed(): floor sub-threshold display so pending never reads 180 ms.
        const displayMs = Math.min(HOLD_DELAY_MS - 1, Math.floor(elapsed));
        setTimer(displayMs);
        setProgress(displayMs / HOLD_DELAY_MS);
      } else if (freezeAtControl) {
        setTimer(elapsed);
        setProgress(1);
      } else {
        const displayMs = Math.min(HOLD_DELAY_MS - 1, Math.floor(elapsed));
        setTimer(displayMs);
        setProgress(displayMs / HOLD_DELAY_MS);
      }
      if (elapsed < durationMs) {
        demoRafId = window.requestAnimationFrame(step);
      } else {
        demoRafId = 0;
      }
    }
    demoRafId = window.requestAnimationFrame(step);
  }

  function runDemo(kind, chordKey = 'c') {
    cancelDemo();
    stopLiveTimers();
    clearClickSuppressTimer();
    activePointerId = null;
    activeKeyboardHoldCode = null;
    suppressNextCapslockClick = false;
    hadChordDuringPress = false;
    lastChordDisplay = '';
    lastChordStateText = '';
    behavior.reset();
    clearAllChordPulses();
    clearAllChordClickSuppressions();

    const runId = ++activeDemoRunId;
    demoRunning = true;
    const demoBtn = demoButtons.find((btn) => btn.dataset.simDemo === kind);
    if (demoBtn) {
      demoBtn.dataset.running = 'true';
    }

    const reducedMotion = reducedMotionMedia.matches;
    const finishDemoMarker = () => {
      if (runId !== activeDemoRunId) return;
      demoRunning = false;
      demoTimers = [];
      if (demoBtn) delete demoBtn.dataset.running;
    };

    if (kind === 'tap') {
      const tapMs = 75;
      if (reducedMotion) {
        behavior.press(0);
        const action = behavior.release(tapMs);
        setCapslockPressed(false);
        setTimer(tapMs);
        setProgress(tapMs / HOLD_DELAY_MS);
        if (action === 'escape') {
          setReadout({
            state: 'escape',
            stateText: 'Escape tapped',
            outputText: '⎋ Escape',
          });
          appendLog('escape', '⎋ Escape', `tapped ${tapMs} ms`);
        }
        finishDemoMarker();
        return;
      }

      behavior.press(0);
      setCapslockPressed(true);
      setTimer(0);
      setProgress(0);
      setReadout({
        state: 'pending',
        stateText: 'Pending',
        outputText: 'Pending…',
      });
      startDemoAnimation(runId, performance.now(), tapMs);

      scheduleDemoStep(runId, tapMs, () => {
        if (demoRafId) {
          window.cancelAnimationFrame(demoRafId);
          demoRafId = 0;
        }
        const action = behavior.release(tapMs);
        setCapslockPressed(false);
        setTimer(tapMs);
        setProgress(tapMs / HOLD_DELAY_MS);
        if (action === 'escape') {
          setReadout({
            state: 'escape',
            stateText: 'Escape tapped',
            outputText: '⎋ Escape',
          });
          appendLog('escape', '⎋ Escape', `tapped ${tapMs} ms`);
        }
        finishDemoMarker();
      });
      return;
    }

    if (kind === 'hold') {
      const holdMs = 320;
      if (reducedMotion) {
        behavior.press(0);
        behavior.promote();
        behavior.release(holdMs);
        setCapslockPressed(false);
        setTimer(holdMs);
        setProgress(1);
        setReadout({
          state: 'control',
          stateText: 'Held Control',
          outputText: '⌃ Control',
        });
        appendLog('control', '⌃ Control', `held ${holdMs} ms`);
        finishDemoMarker();
        return;
      }

      const holdStartMs = performance.now();
      behavior.press(0);
      setCapslockPressed(true);
      setTimer(0);
      setProgress(0);
      setReadout({
        state: 'pending',
        stateText: 'Pending',
        outputText: 'Pending…',
      });
      startDemoAnimation(runId, holdStartMs, holdMs, { freezeAtControl: true });

      scheduleDemoStep(runId, HOLD_DELAY_MS, () => {
        if (promoteDemoToControl(runId)) {
          const elapsed = Math.min(holdMs, Math.max(HOLD_DELAY_MS, performance.now() - holdStartMs));
          setTimer(elapsed);
        }
      });

      scheduleDemoStep(runId, holdMs, () => {
        if (demoRafId) {
          window.cancelAnimationFrame(demoRafId);
          demoRafId = 0;
        }
        behavior.release(holdMs);
        setCapslockPressed(false);
        setTimer(holdMs);
        setProgress(1);
        setReadout({
          state: 'control',
          stateText: 'Held Control',
          outputText: '⌃ Control',
        });
        appendLog('control', '⌃ Control', `held ${holdMs} ms`);
        finishDemoMarker();
      });
      return;
    }

    if (kind === 'chord') {
      const chordMs = 45;
      const releaseDelayMs = 220;
      const normalizedKey = String(chordKey || 'c').toLowerCase();
      const displayKey = formatChordDisplay(normalizedKey);

      if (reducedMotion) {
        behavior.press(0);
        behavior.promote();
        behavior.release(chordMs + releaseDelayMs);
        setCapslockPressed(false);
        setTimer(chordMs);
        setProgress(1);
        pulseChordButton(normalizedKey, 240);
        setReadout({
          state: 'chord',
          stateText: 'Instant chord',
          outputText: `⌃${displayKey}`,
        });
        appendLog('chord', `⌃${displayKey}`, `instant chord at ${chordMs} ms`);
        finishDemoMarker();
        return;
      }

      behavior.press(0);
      setCapslockPressed(true);
      setTimer(0);
      setProgress(0);
      setReadout({
        state: 'pending',
        stateText: 'Pending',
        outputText: 'Pending…',
      });
      startDemoAnimation(runId, performance.now(), chordMs);

      scheduleDemoStep(runId, chordMs, () => {
        if (demoRafId) {
          window.cancelAnimationFrame(demoRafId);
          demoRafId = 0;
        }
        behavior.promote();
        pulseChordButton(normalizedKey, releaseDelayMs + 140);
        setTimer(chordMs);
        setProgress(1);
        setReadout({
          state: 'chord',
          stateText: 'Instant chord',
          outputText: `⌃${displayKey}`,
        });
        appendLog('chord', `⌃${displayKey}`, `instant chord at ${chordMs} ms`);
      });

      scheduleDemoStep(runId, chordMs + releaseDelayMs, () => {
        behavior.release(chordMs + releaseDelayMs);
        setCapslockPressed(false);
        setTimer(chordMs);
        setProgress(1);
        finishDemoMarker();
      });
    }
  }

  /* -- Pointer events on [data-sim-capslock] -- */

  function scheduleClearClickSuppress() {
    clearClickSuppressTimer();
    clearClickSuppressTimerId = window.setTimeout(() => {
      suppressNextCapslockClick = false;
      clearClickSuppressTimerId = 0;
    }, 50);
  }

  capslockBtn.addEventListener('pointerdown', (event) => {
    if (event.pointerType === 'mouse' && event.button !== 0) return;
    if (activePointerId !== null || activeKeyboardHoldCode !== null) return;

    clearClickSuppressTimer();
    activePointerId = event.pointerId;
    suppressNextCapslockClick = true;
    try {
      capslockBtn.setPointerCapture(event.pointerId);
    } catch {
      // Ignore synthetic events without an active pointer ID.
    }
    beginLivePress('pointer');
  });

  capslockBtn.addEventListener('pointerup', (event) => {
    if (activePointerId === null || event.pointerId !== activePointerId) return;
    activePointerId = null;
    try {
      if (capslockBtn.hasPointerCapture?.(event.pointerId)) {
        capslockBtn.releasePointerCapture(event.pointerId);
      }
    } catch {
      // Ignore release errors on synthetic pointers.
    }
    endLivePress();
    scheduleClearClickSuppress();
  });

  capslockBtn.addEventListener('pointercancel', (event) => {
    if (activePointerId === null || event.pointerId !== activePointerId) return;
    activePointerId = null;
    safetyRelease('pointer canceled');
  });

  capslockBtn.addEventListener('lostpointercapture', (event) => {
    if (activePointerId === null || event.pointerId !== activePointerId) return;
    activePointerId = null;
    safetyRelease('capture lost');
  });

  // Fallback for assistive tech / programmatic .click() without pointerdown or keydown.
  capslockBtn.addEventListener('click', () => {
    if (suppressNextCapslockClick) {
      suppressNextCapslockClick = false;
      if (clearClickSuppressTimerId) {
        window.clearTimeout(clearClickSuppressTimerId);
        clearClickSuppressTimerId = 0;
      }
      return;
    }
    runDemo('tap');
  });

  /* -- Companion chord buttons ([data-sim-chord]) -- */

  for (const chordBtn of chordButtons) {
    const key = (chordBtn.dataset.simChord || '').toLowerCase();
    if (!key) continue;

    chordBtn.addEventListener('pointerdown', (event) => {
      if (event.pointerType === 'mouse' && event.button !== 0) return;
      if (!isLivePressed()) return;
      // Keep keyboard focus on Caps Lock when clicking a chord key while holding.
      event.preventDefault();
      suppressChordClickUntilPointerEnds(chordBtn, event.pointerId);
      triggerLiveChord(key);
    });

    chordBtn.addEventListener('click', () => {
      if (suppressedChordClicks.has(chordBtn)) {
        clearChordClickSuppression(chordBtn);
        return;
      }
      if (isLivePressed()) {
        triggerLiveChord(key);
      } else {
        // Single-pointer users clicking a companion key get an instant chord preview.
        runDemo('chord', key);
      }
    });
  }

  /* -- Preset demo buttons ([data-sim-demo]) -- */

  for (const demoBtn of demoButtons) {
    demoBtn.addEventListener('click', () => {
      const demo = (demoBtn.dataset.simDemo || '').toLowerCase();
      if (demo === 'tap' || demo === 'hold' || demo === 'chord') {
        runDemo(demo);
      }
    });
  }

  /* -- Clear button ([data-sim-clear]) -- */

  clearBtn?.addEventListener('click', () => {
    resetToIdle({ clearLog: true });
  });

  /* -- Scoped physical keyboard testing -- */

  window.addEventListener('keydown', (event) => {
    const activeEl = document.activeElement;
    const focusInsideSimulator = Boolean(activeEl && simulator.contains(activeEl));
    const focusOnCapslock = activeEl === capslockBtn;

    // Never interfere with browser shortcuts or typing outside the simulator.
    if (!focusInsideSimulator && !isLivePressed()) return;
    if (event.metaKey || event.altKey) return;

    // Preserve native Tab / Shift+Tab navigation inside the simulator.
    if (event.key === 'Tab') {
      if (activeKeyboardHoldCode !== null) {
        safetyRelease();
      }
      return;
    }

    // Start simulated Caps Lock hold via Space/Enter when focused on the Caps Lock keycap.
    if (focusOnCapslock && (event.code === 'Space' || event.key === ' ' || event.key === 'Enter')) {
      const matchesActiveHold =
        activeKeyboardHoldCode !== null &&
        ((event.code && event.code === activeKeyboardHoldCode) ||
          event.key === activeKeyboardHoldCode);
      if (matchesActiveHold) {
        event.preventDefault();
        return;
      }
      if (event.ctrlKey || event.shiftKey) return;
      event.preventDefault();
      if (event.repeat || activeKeyboardHoldCode !== null || activePointerId !== null) return;
      clearClickSuppressTimer();
      activeKeyboardHoldCode = event.code || event.key;
      suppressNextCapslockClick = true;
      beginLivePress('keyboard');
      return;
    }

    // Support physical CapsLock as hold trigger when focused on the Caps Lock keycap.
    if (
      focusOnCapslock &&
      activeKeyboardHoldCode === null &&
      activePointerId === null &&
      !isLivePressed() &&
      (event.code === 'CapsLock' || event.key === 'CapsLock')
    ) {
      if (event.repeat) return;
      activeKeyboardHoldCode = 'CapsLock';
      beginLivePress('capslock');
      return;
    }

    // While holding Caps Lock (via pointer or keyboard), any companion key promotes immediately.
    if (isLivePressed()) {
      const isActiveHoldKey =
        activeKeyboardHoldCode !== null &&
        ((event.code && event.code === activeKeyboardHoldCode) ||
          event.key === activeKeyboardHoldCode ||
          (activeKeyboardHoldCode === 'CapsLock' &&
            (event.code === 'CapsLock' || event.key === 'CapsLock')));
      if (event.repeat) {
        if (isActiveHoldKey) {
          event.preventDefault();
        }
        return;
      }
      if (isActiveHoldKey) return;

      const companionKey = normalizeCompanionKey(event);
      if (companionKey) {
        event.preventDefault();
        triggerLiveChord(companionKey);
      }
    }
  });

  window.addEventListener('keyup', (event) => {
    if (activeKeyboardHoldCode === null) return;

    const matchesHold =
      (event.code && event.code === activeKeyboardHoldCode) ||
      event.key === activeKeyboardHoldCode ||
      (activeKeyboardHoldCode === 'CapsLock' &&
        (event.code === 'CapsLock' || event.key === 'CapsLock'));

    if (!matchesHold) return;

    if (event.code === 'Space' || event.key === ' ' || event.key === 'Enter') {
      event.preventDefault();
    }

    activeKeyboardHoldCode = null;
    endLivePress();
    if (suppressNextCapslockClick) {
      scheduleClearClickSuppress();
    }
  });

  /* -- Focus / visibility safety release (mirrors NoCaps safety model) -- */

  window.addEventListener('blur', () => {
    safetyRelease('focus lost');
  });

  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      safetyRelease('tab hidden');
    }
  });

  // Silence the 60fps <output> timer from live-region spam; [data-sim-output] announces outcomes.
  if (timerEl && !timerEl.hasAttribute('aria-live')) {
    timerEl.setAttribute('aria-live', 'off');
  }

  // Ensure initial DOM state matches idle contract.
  setCapslockPressed(false);
  setProgress(0);
  if (!simulator.dataset.state) {
    simulator.dataset.state = 'idle';
  }
}

/* -------------------------------------------------------------------------- */
/* Boot                                                                       */
/* -------------------------------------------------------------------------- */

function boot() {
  initThemeToggle();
  initOSTabs();
  initCopyButtons();
  initSimulator();
}

if (typeof document !== 'undefined') {
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot, { once: true });
  } else {
    boot();
  }
}
