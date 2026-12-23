import { render, screen } from '@testing-library/react'
import { beforeEach, describe, expect, it } from 'vitest'
import { RatesAttribution } from '../../src/components/RatesAttribution'
import { StatusBar } from '../../src/components/StatusBar'
import { useDocumentStore } from '../../src/state/documentStore'

describe('rates attribution', () => {
  it('credits CoinGecko with a link, and the ECB via Frankfurter in full form', () => {
    const { container } = render(<RatesAttribution full />)
    const gecko = screen.getByRole('link', { name: 'Powered by CoinGecko' })
    expect(gecko.getAttribute('href')).toBe('https://www.coingecko.com')
    expect(container.textContent).toBe('Powered by CoinGecko · Source: European Central Bank (via Frankfurter)')
    expect(screen.getByRole('link', { name: 'Frankfurter' }).getAttribute('href')).toBe('https://frankfurter.dev')
  })

  describe('status bar', () => {
    beforeEach(() => {
      useDocumentStore.setState({ content: '' })
    })

    it('shows the CoinGecko credit beside the rates age on a sheet with a coin', () => {
      useDocumentStore.setState({ content: '0.5 BTC' })
      render(<StatusBar saveState="saved" online />)
      expect(screen.getByRole('link', { name: 'Powered by CoinGecko' })).toBeTruthy()
      expect(screen.getByText(/Rates not updated yet/)).toBeTruthy()
    })

    it('shows the rates age without the CoinGecko credit on a fiat-only sheet', () => {
      useDocumentStore.setState({ content: '138 EUR' })
      render(<StatusBar saveState="saved" online />)
      expect(screen.getByText(/Rates not updated yet/)).toBeTruthy()
      expect(screen.queryByText('Powered by CoinGecko')).toBeNull()
    })

    it('shows no credit on a sheet that uses no rates', () => {
      useDocumentStore.setState({ content: '2 + 2' })
      render(<StatusBar saveState="saved" online />)
      expect(screen.queryByText('Powered by CoinGecko')).toBeNull()
    })
  })
})
