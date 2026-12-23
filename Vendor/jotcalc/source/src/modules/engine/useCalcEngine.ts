import { useEffect } from 'react'
import { useDocumentStore } from '../../state/documentStore'
import { useRatesStore } from '../../state/ratesStore'
import { evaluateDocument } from './evaluate'

/**
 * Evaluates the document on the main thread whenever its lines change, and
 * again whenever the exchange rates change (`ratesStore.version`).
 *
 * There used to be a second pass in a web worker. A worker is a separate
 * module instance, so it never saw the rates loaded by `initRates` /
 * `refreshRates`, and its result replaced this one about 100ms after each
 * edit with values computed from the hard-coded default rates
 * (tests/e2e/rates.spec.ts pins the fix).
 */
export function useCalcEngine() {
  const { lines, setResults, setIsCalculating } = useDocumentStore()
  const ratesVersion = useRatesStore((state) => state.version)

  useEffect(() => {
    // Read so the effect is visibly keyed on the rates, not only on the text.
    void ratesVersion
    setResults(evaluateDocument(lines, navigator.language))
    setIsCalculating(false)
  }, [lines, ratesVersion, setIsCalculating, setResults])
}
