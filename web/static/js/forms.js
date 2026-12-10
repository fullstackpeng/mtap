const fieldErrors = new WeakMap();
const invalidForms = new WeakSet();
let fieldErrorId = 0;

document.addEventListener("invalid", (event) => {
  const field = event.target;
  if (!field.form) return;
  event.preventDefault();
  let error = fieldErrors.get(field);
  if (!error) {
    const message = document.createElement("span");
    message.id = "validation-message-" + ++fieldErrorId;
    message.className = "block text-sm text-error";
    message.setAttribute("role", "alert");
    field.after(message);
    error = { message, describedBy: field.getAttribute("aria-describedby") };
    fieldErrors.set(field, error);
    field.setAttribute("aria-describedby", [error.describedBy, message.id].filter(Boolean).join(" "));
  }
  field.setAttribute("aria-invalid", "true");
  error.message.textContent = field.validity.valueMissing ? "请填写或选择此项。" : field.validationMessage;
  if (!invalidForms.has(field.form)) {
    const form = field.form;
    invalidForms.add(form);
    queueMicrotask(() => {
      invalidForms.delete(form);
      if (field.isConnected) field.focus();
    });
  }
}, true);

function clearFieldError(event) {
  const field = event.target;
  const error = fieldErrors.get(field);
  if (!error) return;
  error.message.remove();
  field.removeAttribute("aria-invalid");
  if (error.describedBy !== null) field.setAttribute("aria-describedby", error.describedBy);
  else field.removeAttribute("aria-describedby");
  fieldErrors.delete(field);
}
document.addEventListener("input", clearFieldError);
document.addEventListener("change", clearFieldError);
