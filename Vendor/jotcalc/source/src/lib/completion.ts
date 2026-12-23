import type { LineResult } from '../modules/engine/types'
import type { FunctionEntry } from './functionCatalog'

/**
 * Autocomplete (A1, A2): what is being typed, and what to offer for it. The
 * popup is components/Autocomplete.tsx; the ledger owns its keys.
 */

export type CompletionQuery = {
  /** The identifier prefix ending at the caret */
  fragment: string
  /** 0-based column where the fragment starts (what an insert replaces from) */
  start: number
}

export type CompletionVariable = {
  name: string
  /** Current value as shown in the ledger, e.g. `640.00 USD`; null when it has none */
  value: string | null
}

export type CompletionItem =
  | { kind: 'variable'; name: string; label: string; detail: string | null; insert: string }
  | { kind: 'function'; name: string; label: string; detail: string; insert: string }

const FRAGMENT_RE = /[A-Za-z][A-Za-z0-9_]*$/

/**
 * The identifier fragment the caret sits at the end of, or null when no popup
 * should open: on a comment or heading line, inside a quoted string, in the
 * middle of a word, or straight after a digit (`12k`, `200d`, `5m` are number
 * suffixes and units, not names).
 */
export function completionQuery(line: string, col: number): CompletionQuery | null {
  const trimmed = line.trimStart()
  if (trimmed.startsWith('//') || trimmed.startsWith('#')) return null

  const before = line.slice(0, col)
  const match = before.match(FRAGMENT_RE)
  if (!match) return null

  const fragment = match[0]
  const start = col - fragment.length
  const previous = start > 0 ? line[start - 1] : ''
  if (/[0-9.]/.test(previous)) return null
  // Caret in the middle of a word: nothing sensible to complete.
  if (/[A-Za-z0-9_]/.test(line[col] ?? '')) return null
  // An odd number of quotes before the caret means it is inside a string.
  if ((before.split('"').length - 1) % 2 === 1) return null

  return { fragment, start }
}

/**
 * Variables first (alphabetical, with their current values), then functions
 * in catalogue order. Matching is a case-insensitive prefix. A name equal to
 * the fragment is not offered (there is nothing left to complete), and neither
 * is `definingName`, the variable the current line is assigning.
 */
export function completions(
  fragment: string,
  variables: readonly CompletionVariable[],
  functions: readonly FunctionEntry[],
  definingName: string | null,
): CompletionItem[] {
  const needle = fragment.toLowerCase()
  if (needle === '') return []
  const offered = (name: string) => name.toLowerCase().startsWith(needle) && name !== fragment

  const variableItems: CompletionItem[] = variables
    .filter((variable) => offered(variable.name) && variable.name !== definingName)
    .sort((a, b) => a.name.localeCompare(b.name))
    .map((variable) => ({
      kind: 'variable',
      name: variable.name,
      label: variable.name,
      detail: variable.value,
      insert: variable.name,
    }))

  const functionItems: CompletionItem[] = functions
    .filter((fn) => offered(fn.name))
    .map((fn) => ({
      kind: 'function',
      name: fn.name,
      label: fn.signature,
      detail: fn.description,
      insert: `${fn.name}(`,
    }))

  return [...variableItems, ...functionItems]
}

const ASSIGNMENT_RE = /^\s*([A-Za-z][A-Za-z0-9_]*)\s*=(?!=)/

/** The variable a line assigns (`stay = ...` gives `stay`), or null. */
export function definingNameOf(line: string): string | null {
  return line.match(ASSIGNMENT_RE)?.[1] ?? null
}

/**
 * The sheet's variables in document order with their displayed values. A name
 * assigned more than once keeps its first position and its latest value.
 */
export function variableValues(lines: readonly LineResult[]): CompletionVariable[] {
  const byName = new Map<string, CompletionVariable>()
  for (const line of lines) {
    if (line.type !== 'calc') continue
    const name = definingNameOf(line.raw)
    if (name === null) continue
    const value =
      line.error || line.display === undefined
        ? null
        : line.unit
          ? `${line.display} ${line.unit}`
          : line.display
    const existing = byName.get(name)
    if (existing) existing.value = value
    else byName.set(name, { name, value })
  }
  return Array.from(byName.values())
}

/** DOM id of a suggestion, shared by the popup's options and the textarea's `aria-activedescendant`. */
export function completionOptionId(listboxId: string, index: number): string {
  return `${listboxId}-option-${index}`
}
