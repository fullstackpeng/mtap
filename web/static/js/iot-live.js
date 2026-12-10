(() => {
  const table = document.getElementById("iot-live-values");
  const status = document.getElementById("iot-live-status");
  if (!table || !status) return;
  const labels = { current: "已更新", stale: "已过期", waiting: "待上报", unbound: "未绑定", disabled: "停用" };
  const eventSource = new EventSource(table.dataset.source);
  const localTime = (value) => value ? new Date(value).toLocaleString() : "—";

  function render(points) {
    const rows = points.map((point) => {
      const row = document.createElement("tr");
      const value = typeof point.value === "boolean" ? (point.value ? "是" : "否") : point.value;
      for (const text of [point.name, value ?? "—", point.unit || "—", localTime(point.observed_at),
                           localTime(point.received_at), labels[point.state]]) {
        const cell = row.insertCell();
        cell.textContent = text;
      }
      return row;
    });
    if (!rows.length) {
      const row = document.createElement("tr");
      const cell = row.insertCell();
      cell.colSpan = 6;
      cell.textContent = "暂无数据点";
      rows.push(row);
    }
    table.replaceChildren(...rows);
  }

  eventSource.addEventListener("values", (event) => {
    status.textContent = "实时更新已连接";
    render(JSON.parse(event.data));
  });
  eventSource.addEventListener("denied", () => {
    eventSource.close();
    table.replaceChildren();
    status.textContent = "实时数据访问已结束。";
  });
  eventSource.addEventListener("error", () => {
    if (eventSource.readyState === EventSource.CLOSED) {
      table.replaceChildren();
      status.textContent = "实时数据当前不可用。";
    } else {
      status.textContent = "实时连接中断，正在重连…";
    }
  });
  window.addEventListener("pagehide", () => eventSource.close(), { once: true });
})();
