import { Controller } from "@hotwired/stimulus"

// The guided setup's questions: as many level boxes as the number says, the
// price beside them as it's typed, and pages to choose from.
export default class extends Controller {
  static targets = ["count", "rows", "blank", "example", "lines", "total", "extraName", "extraPrice", "levy", "paste", "there"]
  static values = { pages: String }

  connect() {
    this.spare = []
    this.made = 0
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  fewer() { this.step(-1) }
  more() { this.step(1) }

  step(by) {
    this.countTarget.value = this.limit(Number(this.countTarget.value) + by)
    this.count()
  }

  limit(number) {
    return Math.min(Number(this.countTarget.max), Math.max(Number(this.countTarget.min), Math.round(number) || 0))
  }

  // Boxes taken away come back as they were if the number goes up again.
  count(event) {
    if (this.countTarget.value === "") return
    const wanted = this.limit(Number(this.countTarget.value))
    if (event?.type === "change") this.countTarget.value = wanted
    const rows = this.rowsTarget.children
    while (rows.length > wanted) this.spare.push(this.rowsTarget.removeChild(rows[rows.length - 1]))
    while (rows.length < wanted) this.rowsTarget.append(this.spare.pop() ?? this.newRow())
    this.price()
  }

  newRow() {
    const holder = document.createElement("div")
    holder.innerHTML = this.blankTarget.innerHTML.replaceAll("NEW", `new${this.made++}`)
    return holder.firstElementChild
  }

  // What a new member would pay: the first level, and anything extra. Those
  // the site has already aren't on this page, so their lines stay as they are.
  price() {
    if (!this.hasExampleTarget) return
    const first = this.hasRowsTarget && !this.element.querySelector("#guide_levels_there") && this.rowsTarget.firstElementChild
    if (first && first.querySelector("[data-field=price]")) this.line("level", first.querySelector("[data-field=name]").value, first.querySelector("[data-field=price]").value)
    this.thereTargets.forEach(box => this.line(box.dataset.which, box.dataset.name, box.value))
    if (this.hasExtraPriceTarget) this.line("extra", this.extraNameTarget.value, this.element.querySelector("#guide_extra_yes").checked ? this.extraPriceTarget.value : "")
    if (this.hasLevyTarget) {
      const name = this.levyTarget.closest("fieldset").querySelector("[data-field=name]").value.trim()
      const levy = Number(this.levyTarget.value.replace(/[$, ]/g, "")) ? this.levyTarget.value : ""
      this.line("levy", name && this.levyTarget.dataset.line.replace("NAME", () => name), levy)
    }
    const rows = [...this.linesTarget.rows]
    const total = rows.reduce((sum, row) => sum + Number(row.cells[1].textContent), 0)
    this.totalTarget.textContent = `${this.totalTarget.textContent.trim().split(" ")[0]} ${total.toFixed(2)}`
    this.exampleTarget.hidden = rows.length === 0
  }

  line(which, name, price) {
    const amount = Number(price.replace(/[$, ]/g, "") || NaN)
    let row = this.linesTarget.querySelector(`[data-which=${which}]`)
    if (!name.trim() || Number.isNaN(amount)) return row?.remove()

    if (!row) {
      row = this.linesTarget.insertRow(which === "level" ? 0 : -1)
      row.dataset.which = which
      row.append(document.createElement("td"), document.createElement("td"))
    }
    row.cells[0].textContent = name
    row.cells[1].textContent = amount.toFixed(2)
  }

  // A group's home page, access, levy or code, put on every card. With no
  // value of its own, a button copies the first card's.
  same({ currentTarget: { dataset: { field, value } } }) {
    const boxes = this.element.querySelectorAll(`.group_card [data-field=${field}]`)
    boxes.forEach(box => { box.value = value ?? boxes[0].value })
    this.price()
  }

  paste() {
    const names = [...new Set(this.pasteTarget.value.split("\n").map(name => name.trim()).filter(Boolean))].slice(0, Number(this.countTarget.max))
    if (!names.length) return
    this.countTarget.value = names.length
    this.count()
    this.rowsTarget.querySelectorAll("[data-field=name]").forEach((box, i) => { box.value = names[i] })
    this.pasteTarget.value = ""
  }

  findPages(event) {
    const box = event.target
    clearTimeout(this.timer)
    this.timer = setTimeout(async () => {
      const response = await fetch(`${this.pagesValue}?q=${encodeURIComponent(box.value)}`, { headers: { Accept: "text/html" } })
      if (response.ok) box.list.innerHTML = await response.text()
    }, 200)
  }
}
