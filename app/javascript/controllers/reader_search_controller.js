import { Controller } from "@hotwired/stimulus"

// A box to choose a reader in: as a name is typed, the browser lists the
// readers with it. The server finds the reader from what's in the box.
export default class extends Controller {
  static targets = ["box", "list"]
  static values = { url: String }

  disconnect() {
    clearTimeout(this.timer)
  }

  typed() {
    clearTimeout(this.timer)
    const text = this.boxTarget.value.trim()
    if (text.length < 2 || this.chosen(text)) return
    this.timer = setTimeout(() => this.search(text), 250)
  }

  chosen(text) {
    return [...this.listTarget.children].some((option) => option.value === text)
  }

  async search(text) {
    const response = await fetch(`${this.urlValue}?${new URLSearchParams({ q: text })}`, { headers: { Accept: "application/json" } })
    if (!response.ok || this.boxTarget.value.trim() !== text) return
    const found = await response.json()
    this.listTarget.replaceChildren(...found.map(({ value, about }) => {
      const option = document.createElement("option")
      option.value = value
      option.label = about ? `${value}, ${about}` : value
      return option
    }))
  }
}
