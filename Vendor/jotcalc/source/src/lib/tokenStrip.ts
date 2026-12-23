import type { LineResult } from '../modules/engine/types'
import { sheetVariables } from './editPipeline'

/**
 * The phone token strip (M4; MobileEditor artboard, above the keypad): the
 * sheet's variables, then the units its results are in, each one tap away.
 */

export type StripToken = { kind: 'variable' | 'unit'; text: string }

/**
 * Variables in document order (every name assigned with `name = ...`), then
 * the distinct units of the lines that evaluated, in the order they first
 * appear. A unit spelled like a variable is listed once, as the variable.
 */
export function stripTokens(lines: readonly string[], results: readonly LineResult[] | undefined): StripToken[] {
  const variables = sheetVariables(lines)
  const seen = new Set(variables)
  const units: string[] = []
  for (const result of results ?? []) {
    const unit = result.error ? undefined : result.unit?.trim()
    if (!unit || seen.has(unit)) continue
    seen.add(unit)
    units.push(unit)
  }
  return [
    ...variables.map((text): StripToken => ({ kind: 'variable', text })),
    ...units.map((text): StripToken => ({ kind: 'unit', text })),
  ]
}

/** A word, number or closing bracket the next token would run into. */
const JOINS_WORD = /[\p{L}\p{N})_%]$/u

/**
 * What a chip types, given the text just before the caret: the token, with a
 * space in front when it would otherwise run into the word or number there
 * (`5` then `USD` gives `5 USD`, never `5USD`). After a space, an operator or
 * an opening bracket it goes in as it is.
 */
export function chipInsertion(before: string, token: string): string {
  return JOINS_WORD.test(before) ? ` ${token}` : token
}
