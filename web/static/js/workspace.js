const authorizedForms = new WeakSet();
let pendingConfirmation;

document.addEventListener("submit", (event) => {
  const form = event.target;
  if (!form.matches("form[data-confirm]")) return;
  if (authorizedForms.delete(form)) return;
  const confirmation = document.getElementById("operation-confirmation");
  event.preventDefault();
  event.stopImmediatePropagation();
  pendingConfirmation = { form, submitter: event.submitter };
  confirmation.querySelector("[data-confirm-message]").textContent = form.dataset.confirm;
  confirmation.querySelector("[data-confirm-button]").textContent = form.dataset.confirmLabel || "确认";
  confirmation.returnValue = "";
  confirmation.showModal();
}, true);

document.addEventListener("close", (event) => {
  const confirmation = event.target;
  if (confirmation.id !== "operation-confirmation") return;
  const pending = pendingConfirmation;
  pendingConfirmation = undefined;
  if (confirmation.returnValue !== "confirm" || !pending?.form.isConnected) return;
  authorizedForms.add(pending.form);
  pending.form.requestSubmit(pending.submitter || undefined);
  authorizedForms.delete(pending.form);
}, true);

document.addEventListener("htmx:beforeSwap", (event) => {
  const target = event.detail.xhr.getResponseHeader("HX-Retarget");
  if (target?.endsWith("feedback") || target === "#management-editor") {
    event.detail.shouldSwap = true;
  }
});
