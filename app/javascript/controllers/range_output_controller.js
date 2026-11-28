import { Controller } from "@hotwired/stimulus";

// Connects to data-controller="range-output"
// Shows a range slider's value as a signed monthly amount while it is dragged.
export default class extends Controller {
  static targets = ["input", "output"];

  connect() {
    this.update();
  }

  update() {
    const value = parseInt(this.inputTarget.value, 10) || 0;
    const sign = value > 0 ? "+" : value < 0 ? "−" : "";
    this.outputTarget.textContent = `${sign}$${Math.abs(value).toLocaleString()}/month`;
  }
}
