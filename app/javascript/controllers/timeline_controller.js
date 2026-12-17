import { Controller } from "@hotwired/stimulus"

const SNAP_DISTANCE = 240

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

  snap() {
    const marker = this.markerTarget.getBoundingClientRect()
    const offset = (year) => year.getBoundingClientRect().top - marker.top
    const year = this.yearTargets.find((year) => Math.abs(offset(year)) < SNAP_DISTANCE)

    if (year === this.snapped) return

    this.snapped = year && offset(year) ? year : undefined
    if (this.snapped) window.scrollBy({ top: offset(year) })
  }
}
