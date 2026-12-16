import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["marker", "year"]

  connect() {
    this.update()
  }

  update() {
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
