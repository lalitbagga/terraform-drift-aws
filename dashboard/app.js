const API_URL = "https://8zg1x51wne.execute-api.us-east-2.amazonaws.com";

const elements = {
  project: document.querySelector("#project-select"),
  severity: document.querySelector("#severity-filter"),
  refresh: document.querySelector("#refresh-button"),
  lastUpdated: document.querySelector("#last-updated"),
  total: document.querySelector("#total-events"),
  high: document.querySelector("#high-count"),
  medium: document.querySelector("#medium-count"),
  low: document.querySelector("#low-count"),
  count: document.querySelector("#event-count"),
  list: document.querySelector("#events-list"),
  loading: document.querySelector("#loading-state"),
  error: document.querySelector("#error-state"),
  errorMessage: document.querySelector("#error-message"),
  empty: document.querySelector("#empty-state"),
};

let events = [];

function escapeHtml(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

function formatTimestamp(timestamp) {
  return new Intl.DateTimeFormat("en-CA", {
    dateStyle: "medium",
    timeStyle: "short",
  }).format(new Date(timestamp));
}

function eventSeverity(event) {
  if (Number(event.high_count) > 0) return "HIGH";
  if (Number(event.medium_count) > 0) return "MEDIUM";
  return "LOW";
}

function flattenChanges(changes = {}) {
  return ["HIGH", "MEDIUM", "LOW"].flatMap((severity) =>
    (changes[severity] || []).map((change) => ({ ...change, severity })),
  );
}

function updateMetrics(data) {
  elements.total.textContent = data.length;
  elements.high.textContent = data.reduce((sum, event) => sum + Number(event.high_count || 0), 0);
  elements.medium.textContent = data.reduce((sum, event) => sum + Number(event.medium_count || 0), 0);
  elements.low.textContent = data.reduce((sum, event) => sum + Number(event.low_count || 0), 0);
}

function renderEvents() {
  const selectedSeverity = elements.severity.value;
  const filtered = selectedSeverity === "ALL"
    ? events
    : events.filter((event) => eventSeverity(event) === selectedSeverity);

  elements.list.innerHTML = "";
  elements.empty.hidden = filtered.length !== 0;
  elements.count.textContent = `${filtered.length} event${filtered.length === 1 ? "" : "s"}`;

  filtered.forEach((event) => {
    const severity = eventSeverity(event);
    const resources = flattenChanges(event.changes);
    const card = document.createElement("article");
    card.className = "event-card";
    card.innerHTML = `
      <div class="event-topline">
        <div>
          <p class="event-time">${escapeHtml(formatTimestamp(event.timestamp))}</p>
          <h3 class="event-title">${escapeHtml(event.project)}</h3>
        </div>
        <div class="badges">
          <span class="badge ${severity.toLowerCase()}">${severity}</span>
          <span class="badge status">${escapeHtml(event.status || "CLASSIFIED")}</span>
        </div>
      </div>
      <div class="resource-list">
        ${resources.map((resource) => `
          <div class="resource">
            <span class="resource-address" title="${escapeHtml(resource.address)}">${escapeHtml(resource.address)}</span>
            <span class="resource-type">${escapeHtml(resource.type)}</span>
            <span class="resource-action">${escapeHtml((resource.actions || []).join(" + "))}</span>
          </div>
        `).join("")}
      </div>
    `;
    elements.list.appendChild(card);
  });
}

async function loadEvents() {
  elements.refresh.disabled = true;
  elements.loading.hidden = false;
  elements.error.hidden = true;
  elements.empty.hidden = true;
  elements.list.innerHTML = "";

  try {
    const project = encodeURIComponent(elements.project.value);
    const response = await fetch(`${API_URL}/drift-history?project=${project}`);
    if (!response.ok) {
      throw new Error(`API returned HTTP ${response.status}`);
    }

    const payload = await response.json();
    events = Array.isArray(payload.events) ? payload.events : [];
    updateMetrics(events);
    renderEvents();
    elements.lastUpdated.textContent = new Intl.DateTimeFormat("en-CA", {
      hour: "numeric",
      minute: "2-digit",
      second: "2-digit",
    }).format(new Date());
  } catch (error) {
    events = [];
    updateMetrics(events);
    elements.loading.hidden = true;
    elements.error.hidden = false;
    elements.errorMessage.textContent = error.message;
  } finally {
    elements.loading.hidden = true;
    elements.refresh.disabled = false;
  }
}

elements.refresh.addEventListener("click", loadEvents);
elements.project.addEventListener("change", loadEvents);
elements.severity.addEventListener("change", renderEvents);

loadEvents();
setInterval(loadEvents, 60_000);
