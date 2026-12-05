// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/calendar.ts (D-055: display-only, six weeks,
// Monday-first, noon-anchored so a DST boundary cannot shift a cell's date).

export const WEEKS = 6
export const DAYS_IN_WEEK = 7
export const WEEKDAY_LABELS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

export const MONTH_NAMES = [
  "January",
  "February",
  "March",
  "April",
  "May",
  "June",
  "July",
  "August",
  "September",
  "October",
  "November",
  "December",
]

export function weekKey(w) {
  return w.map(d => `${d.day}${d.inMonth ? "M" : "x"}${d.isToday ? "T" : ""}`).join("-")
}

export function shiftMonth(anchor, delta) {
  const idx = anchor.month - 1 + delta
  return {
    year: anchor.year + Math.floor(idx / 12),
    month: (((idx % 12) + 12) % 12) + 1,
  }
}

export function monthGrid(anchor, today) {
  const { year, month } = anchor
  const firstJsDay = new Date(year, month - 1, 1).getDay()
  const leadingOffset = (firstJsDay + 6) % 7
  const start = new Date(year, month - 1, 1 - leadingOffset, 12)

  const weeks = []
  for (let row = 0; row < WEEKS; row++) {
    const rowCells = []
    for (let col = 0; col < DAYS_IN_WEEK; col++) {
      const cell = new Date(start)
      cell.setDate(start.getDate() + row * DAYS_IN_WEEK + col)
      const day = cell.getDate()
      const inMonth = cell.getMonth() + 1 === month && cell.getFullYear() === year
      const isToday =
        inMonth && day === today.d && cell.getMonth() + 1 === today.m && cell.getFullYear() === today.y
      rowCells.push({ day, inMonth, isToday })
    }
    weeks.push(rowCells)
  }

  return { monthLabel: `${MONTH_NAMES[month - 1]} ${year}`, weeks }
}
