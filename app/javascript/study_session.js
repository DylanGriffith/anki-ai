// Client-side study session.
//
// The server pre-renders both sides of every queued card into
// #study-session-data. This module runs the whole session — reveal, rating,
// keyboard shortcuts — with no page loads between cards, sends each review to
// the idempotent POST /sync endpoint, and keeps working offline: when the
// network is unavailable reviews accumulate in an IndexedDB outbox and are
// flushed automatically when the connection returns.
//
// Deliberately framework-free vanilla JS (no Stimulus/Turbo dependencies).

const SYNC_ENDPOINT = "/sync"

// Diagnostics + resilience: surface any boot/async failure instead of a
// silently empty study page, and clear the boot flag so turbo:load can retry.
window.__studyErrors = []
window.addEventListener("error", (event) => window.__studyErrors.push(`error: ${event.message}`))
window.addEventListener("unhandledrejection", (event) => window.__studyErrors.push(`rejection: ${event.reason}`))

function boot() {
  const dataEl = document.getElementById("study-session-data")
  const root = document.getElementById("study-session")
  if (!dataEl || !root || root.dataset.booted) return
  root.dataset.booted = "1"
  try {
    const data = JSON.parse(dataEl.textContent)
    // Note-type CSS comes from user-controlled decks; injecting via
    // textContent (never innerHTML) keeps it from breaking out of the tag.
    const styleEl = document.getElementById("study-card-css")
    if (styleEl) styleEl.textContent = data.css || ""
    const session = new StudySession(root, data)
    session.start().catch((error) => window.__studyErrors.push(`start: ${error && error.message || error}`))
    window.__studySession = session // testing hook
  } catch (error) {
    window.__studyErrors.push(`boot: ${error && error.message || error}`)
    delete root.dataset.booted // allow a retry on the next turbo:load
  }
}

class StudySession {
  constructor(root, data) {
    this.root = root
    this.data = data
    this.cardEl = root.querySelector(".study-card")
    this.barEl = root.querySelector(".answer-bar")
    this.statusEl = root.querySelector(".sync-status")
    this.countEls = document.querySelectorAll("#study-counts [data-category]")
    this.cards = data.cards
    this.index = 0
    this.retries = []
    this.remaining = { new: 0, retry: 0, review: 0 }
    this.currentCard = null
    this.revealed = false
    this.completed = false
    this.reviewed = 0
    this.pending = 0
    this.synced = 0
    this.offline = !navigator.onLine
    this.ready = false
    this.mediaWarmed = false
    this.mediaWarmController = null
    this.shownAt = 0
    this.flushing = false
    this.outbox = new Outbox()
  }

  async start() {
    await this.outbox.open()
    this.ready = true
    // A cached offline page may contain cards that were already reviewed but
    // not yet synced; skip them so no card is reviewed twice before syncing.
    const queued = await this.outbox.reviewedCardIds()
    this.cards = this.data.cards.filter((card) => !queued.has(card.id))
    for (const card of this.cards) this.remaining[card.category] += 1
    this.pending = await this.outbox.count()
    this.updateStatus()
    this.render()
    this.flush() // leftover ops from a previous session
    this.warmCaches()
    // Turbo keeps the old document alive while the next one loads. Stop
    // background media downloads as soon as the user leaves this session;
    // otherwise a large deck can keep saturating the connection on the deck
    // list long after the study page has disappeared.
    document.addEventListener("turbo:before-visit", () => this.cancelWarmCaches(), { once: true })
    window.addEventListener("pagehide", () => this.cancelWarmCaches(), { once: true })
    window.addEventListener("online", () => { this.offline = false; this.flush() })
    window.addEventListener("offline", () => { this.offline = true; this.updateStatus() })
    document.addEventListener("keydown", (event) => this.onKeydown(event))
  }

  // ---- session flow --------------------------------------------------

  render() {
    const nextRetry = this.retries[0]
    const nextCard = this.cards[this.index]
    // Show due retries between cards. When the original queue runs out,
    // study the earliest retry ahead of time so the session can finish.
    const card = nextRetry && (!nextCard || nextRetry.due <= Date.now()) ? this.retries.shift() : nextCard
    this.currentCard = card
    this.renderCounts()
    if (!card) return this.renderComplete()
    this.revealed = false
    this.completed = false
    this.shownAt = performance.now()
    this.cardEl.innerHTML = card.question_html
    const box = this.cardEl.querySelector("input.typebox")
    if (box) box.focus()
    this.autoplay()
    this.barEl.innerHTML = ""
    this.barEl.appendChild(this.button("Show Answer", "btn btn--block", () => this.reveal()))
    this.updateStatus()
  }

  renderCounts() {
    for (const item of this.countEls) {
      const category = item.dataset.category
      const count = item.querySelector("[data-count]")
      const value = String(this.remaining[category])
      if (count.textContent !== value) count.textContent = value
      if (category === this.currentCard?.category) item.setAttribute("aria-current", "true")
      else item.removeAttribute("aria-current")
    }
  }

  reveal() {
    if (this.revealed || !this.currentCard || this.saving) return
    this.revealed = true
    const card = this.currentCard
    const typed = this.cardEl.querySelector("input.typebox")?.value ?? ""
    this.cardEl.innerHTML = card.answer_html
    this.applyTypedAnswer(card, typed)
    this.autoplay()
    this.barEl.innerHTML = ""
    const labels = ["Again", "Hard", "Good", "Easy"]
    const styles = ["btn btn--danger", "btn btn--secondary", "btn", "btn btn--easy"]
    labels.forEach((label, i) => {
      const interval = card.intervals[i]
      const btn = this.button(interval ? `${label} <small>${interval}</small>` : label, styles[i], () => this.rate(i + 1))
      btn.name = "rating"
      btn.value = String(i + 1)
      this.barEl.appendChild(btn)
    })
  }

  async rate(rating) {
    if (!this.revealed || !this.currentCard || this.saving) return
    const card = this.currentCard
    const reviewedAt = new Date()
    const op = {
      op_id: newOpId(),
      kind: "review",
      payload: {
        card_id: card.id,
        rating: rating,
        duration_ms: Math.round(performance.now() - this.shownAt),
        reviewed_at: reviewedAt.toISOString()
      }
    }
    // Persist before showing the next card. The outbox sends an Again rating
    // before any later attempt on the same card, even if the network changes.
    this.saving = true
    try {
      await this.outbox.add(op)
      this.revealed = false
    } catch {
      this.statusEl.hidden = false
      this.statusEl.textContent = "Could not save this review. Select your rating to try again."
      return
    } finally {
      this.saving = false
    }
    this.remaining[card.category] -= 1
    if (card.category !== "retry") {
      this.reviewed += 1
      this.index += 1
    }
    if (rating === 1 && card.retry_delay) {
      this.retries.push({ ...card, category: "retry", intervals: card.retry_intervals,
        due: reviewedAt.getTime() + card.retry_delay * 1000 })
      this.retries.sort((a, b) => a.due - b.due)
      this.remaining.retry += 1
    }
    this.pending = await this.outbox.count()
    this.render()
    this.flush()
  }

  renderComplete() {
    this.completed = true
    this.barEl.innerHTML = ""
    const done = document.createElement("a")
    done.href = this.data.done_url
    done.className = "btn btn--secondary btn--block"
    done.textContent = "Back to deck"
    this.barEl.appendChild(done)

    const plural = (n) => `${n} review${n === 1 ? "" : "s"}`
    if (this.reviewed > 0) {
      const message = this.offline
        ? `<p class="muted">${plural(this.pending)} saved offline — they will sync automatically when you are back online.</p>`
        : ""
      const progress = this.offline ? "." : this.pending > 0 ? ". Syncing reviews…" : " and synced. Reloading…"
      this.cardEl.innerHTML = `
        <div class="card">
          <p><strong>Session complete.</strong> ${this.reviewed} card${this.reviewed === 1 ? "" : "s"} reviewed${progress}</p>
          ${message}
        </div>`
      if (!this.offline && this.pending === 0 && !this.reloadTimer) {
        this.reloadTimer = setTimeout(() => {
          this.reloadTimer = null
          if (this.root.isConnected && !this.offline && this.pending === 0) location.reload()
        }, 1200)
      }
    } else {
      this.cardEl.innerHTML = `
        <div class="card">
          <p><strong>All caught up.</strong> Every card in this queue was already reviewed offline and is waiting to sync.</p>
        </div>`
    }
    this.updateStatus()
  }

  // {{type:Field}} cards: build the typed-answer comparison at reveal time
  // from the value the user typed and the expected answer the server sent.
  applyTypedAnswer(card, typed) {
    if (card.typed_answer === undefined) return
    const marks = this.cardEl.querySelectorAll(".typed")
    if (!marks.length) return
    const html = typed === card.typed_answer
      ? `<div class="typed typed--ok">${escapeHtml(typed)}</div>`
      : `<div class="typed typed--bad">${escapeHtml(typed)}</div>` +
        `<div class="typed typed--correct">${escapeHtml(card.typed_answer)}</div>`
    marks[0].outerHTML = html
    marks.forEach((mark, i) => { if (i > 0) mark.remove() })
  }

  // ---- sync ----------------------------------------------------------

  async flush() {
    if (!this.root.isConnected) return
    if (this.flushing) {
      this.flushRequested = true
      return
    }
    this.flushing = true
    try {
      if (navigator.onLine) {
        const ops = (await this.outbox.all()).slice(0, 1000)
        if (ops.length) await this.handleResults(await syncOps(ops), ops)
        this.offline = false
      }
    } catch {
      this.offline = true
    } finally {
      this.pending = await this.outbox.count()
      this.flushing = false
      if (this.completed && this.root.isConnected) this.renderComplete()
      else this.updateStatus()
    }
    if (this.flushRequested) {
      this.flushRequested = false
      return this.flush()
    }
    // The online event can be missed on sleeping devices or captive portals.
    if (this.pending > 0) this.scheduleRetry()
  }

  scheduleRetry() {
    if (this.retryTimer) return
    this.retryTimer = setTimeout(() => {
      this.retryTimer = null
      if (this.pending > 0) this.flush()
    }, 5000)
  }

  async handleResults(results, ops) {
    const byId = new Map(results.map((r) => [r.op_id, r.status]))
    // "stale": the server already has a newer review for that card (two tabs,
    // an old outbox flushed late); the op is acknowledged, not retried.
    const definitive = ["applied", "duplicate", "invalid", "stale"]
    const removals = ops
      .filter((op) => definitive.includes(byId.get(op.op_id)))
      .map((op) => this.outbox.remove(op.op_id))
    await Promise.all(removals)
    // Every op that got a definitive answer from the server is fully synced
    // (applied now, or already applied — the ledger makes both equivalent).
    this.synced += removals.length
    const dropped = ops.filter((op) => byId.get(op.op_id) === "invalid")
    if (dropped.length) console.warn("sync dropped invalid ops:", dropped)
  }

  updateStatus() {
    if (!this.statusEl) return
    const plural = (n) => `${n} review${n === 1 ? "" : "s"}`
    if (this.pending > 0) {
      this.statusEl.hidden = false
      this.statusEl.textContent = this.offline
        ? `Offline — ${plural(this.pending)} saved, will sync when back online`
        : `${plural(this.pending)} pending sync…`
    } else if (this.offline) {
      this.statusEl.hidden = false
      this.statusEl.textContent = "Offline — reviews will sync when back online"
    } else {
      this.statusEl.hidden = true
    }
  }

  // ---- offline caches ------------------------------------------------

  // Warm the service worker caches so this session survives going offline.
  // Page/assets and media are independent: a slow audio warm-up must not
  // delay the page cache becoming ready.
  async warmCaches() {
    if ("serviceWorker" in navigator) {
      try { await navigator.serviceWorker.ready } catch { /* no SW */ }
    }
    if (!this.root.isConnected || !navigator.onLine) return
    this.mediaWarmController = new AbortController()
    const page = this.warmPage().then((warmed) => { this.pageWarmed = warmed })
    const media = this.warmMedia()
    await Promise.all([page, media])
  }

  cancelWarmCaches() {
    this.mediaWarmController?.abort()
  }

  async warmMedia() {
    const urls = new Set()
    const parser = new DOMParser()
    // Use the filtered queue, not data.cards: cards already reviewed offline
    // do not need to consume bandwidth again.
    for (const card of this.cards) {
      for (const html of [card.question_html, card.answer_html]) {
        const doc = parser.parseFromString(html, "text/html")
        doc.querySelectorAll("[src]").forEach((el) => {
          const src = el.getAttribute("src")
          if (src && /^\/decks\/\d+\/media\//.test(src)) urls.add(src)
        })
      }
    }

    // One request at a time, yielding between files, keeps media warming from
    // starving HTML/sync requests on mobile connections and small Puma pools.
    // The queue is still warmed in card order, so the next cards get priority.
    const signal = this.mediaWarmController?.signal
    let completed = true
    for (const url of urls) {
      if (!this.root.isConnected || !navigator.onLine || signal?.aborted) {
        completed = false
        break
      }
      try {
        await fetch(url, { signal, headers: { "X-Anki-Cache-Warm": "1" } })
      } catch {
        completed = false
        break // went offline, left the page, or the server became unavailable
      }
      // Give navigation and user input a chance to run between downloads.
      await new Promise((resolve) => setTimeout(resolve, 0))
    }
    this.mediaWarmed = completed
  }

  async warmPage() {
    const signal = this.mediaWarmController?.signal
    let completed = true
    // The page itself: ask for HTML so the service worker treats it as a
    // navigation and caches it under the current user.
    try {
      await fetch(location.pathname + location.search, {
        signal,
        headers: { accept: "text/html", "X-Anki-Cache-Warm": "1" }
      })
    } catch { /* the page may already be cached; continue with its assets */ }
    // Assets already loaded by this page (propshaft fingerprints them, so
    // they are immutable and safe to cache).
    const assets = new Set()
    document.querySelectorAll('link[rel="stylesheet"]').forEach((link) => {
      if (link.href && link.href.startsWith(location.origin)) assets.add(link.href)
    })
    performance.getEntriesByType("resource").forEach((entry) => {
      if (entry.name.startsWith(location.origin + "/assets/")) assets.add(entry.name)
    })
    for (const url of assets) {
      if (!this.root.isConnected || signal?.aborted) { completed = false; break }
      try {
        await fetch(url, { signal, headers: { "X-Anki-Cache-Warm": "1" } })
      } catch { /* a missing asset must not block the rest of the warm-up */ }
    }
    return completed
  }

  // ---- small helpers -------------------------------------------------

  autoplay() {
    this.cardEl.querySelectorAll("audio[data-autoplay]").forEach((audio) => {
      audio.play().catch(() => {}) // autoplay policies; best-effort like Anki
    })
  }

  button(labelHtml, className, onClick) {
    const btn = document.createElement("button")
    btn.type = "button"
    btn.className = className
    btn.innerHTML = labelHtml
    btn.addEventListener("click", onClick)
    return btn
  }

  onKeydown(event) {
    if (!this.root.isConnected || !this.currentCard || this.saving) return
    if (event.key === "Enter" && event.target.classList?.contains("typebox")) {
      event.preventDefault()
      this.reveal()
      return
    }
    if (event.target.closest?.("input, textarea, select")) return
    const ratingKey = event.key.match(/^[1-4]$/)
    if (ratingKey && this.revealed) {
      const btn = this.barEl.querySelector(`button[name="rating"][value="${ratingKey[0]}"]`)
      if (btn) { event.preventDefault(); btn.click() }
      return
    }
    if ((event.key === " " || event.key === "Enter") && !this.revealed) {
      const btn = this.barEl.querySelector("button")
      if (btn) { event.preventDefault(); btn.click() }
    }
  }
}

// POST /sync with CSRF token; resolves to the per-op results array.
async function syncOps(ops) {
  const token = document.querySelector('meta[name="csrf-token"]')?.content || ""
  const response = await fetch(SYNC_ENDPOINT, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Accept": "application/json",
      "X-CSRF-Token": token
    },
    body: JSON.stringify({ ops })
  })
  if (!response.ok) throw new Error(`sync failed (${response.status})`)
  const body = await response.json()
  return body.results || []
}

// IndexedDB outbox of ops waiting to sync. Keyed by op_id; rows carry
// queued_at so batches flush in review order.
class Outbox {
  async open() {
    this.db = await new Promise((resolve, reject) => {
      const request = indexedDB.open("anki-offline", 1)
      request.onupgradeneeded = () => {
        const db = request.result
        const store = db.createObjectStore("outbox", { keyPath: "op_id" })
        store.createIndex("queued_at", "queued_at")
      }
      request.onsuccess = () => resolve(request.result)
      request.onerror = () => reject(request.error)
    })
  }

  store(mode) {
    return this.db.transaction("outbox", mode).objectStore("outbox")
  }

  wrap(request) {
    return new Promise((resolve, reject) => {
      request.onsuccess = () => resolve(request.result)
      request.onerror = () => reject(request.error)
    })
  }

  async add(op) {
    return this.wrap(this.store("readwrite").put({ ...op, queued_at: Date.now() }))
  }

  async remove(opId) {
    return this.wrap(this.store("readwrite").delete(opId))
  }

  async all() {
    const rows = await this.wrap(this.store("readonly").getAll())
    return rows.sort((a, b) => a.queued_at - b.queued_at)
  }

  async count() {
    return this.wrap(this.store("readonly").count())
  }

  async reviewedCardIds() {
    const rows = await this.all()
    return new Set(rows.filter((r) => r.kind === "review").map((r) => r.payload.card_id))
  }
}

function newOpId() {
  return crypto.randomUUID ? crypto.randomUUID() : `op-${Date.now()}-${Math.random().toString(36).slice(2)}`
}

function escapeHtml(text) {
  return String(text)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
}

// Boot last: class declarations are in the temporal dead zone until the module
// finishes evaluating, so the initial call must come after them.
boot()
document.addEventListener("turbo:load", boot)
