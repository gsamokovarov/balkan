import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["track", "marker", "year"]

  connect() {
    this.observer = new ResizeObserver(() => this.update())
    this.observer.observe(this.yearTargets.at(-1).parentElement)
    this.update()
  }

  disconnect() {
    this.observer.disconnect()
  }

  update() {
    const lastYear = this.yearTargets.at(-1)
    const tail = lastYear.parentElement.getBoundingClientRect().bottom - lastYear.getBoundingClientRect().bottom
    this.trackTarget.style.setProperty("--timeline-tail", `${tail}px`)

    const marker = this.markerTarget.getBoundingClientRect()
    const middle = marker.top + marker.height / 2
    const current = this.yearTargets.findLast((year) => year.getBoundingClientRect().top <= middle) ?? this.yearTargets[0]

    if (current === this.current) return

    this.markerTarget.classList.remove(...this.yearTargets.map((year) => year.dataset.theme))
    this.markerTarget.classList.add(current.dataset.theme)
    this.markerTarget.hash = current.hash
    this.current = current
  }
}
