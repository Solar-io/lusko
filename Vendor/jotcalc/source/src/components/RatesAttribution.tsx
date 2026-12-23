/**
 * Where the exchange rates come from. CoinGecko's terms ask for a visible
 * "Powered by CoinGecko" credit (legible, 10px or larger, may link to
 * coingecko.com); the fiat rates are European Central Bank reference rates
 * served by Frankfurter.
 */
export function RatesAttribution({ full = false }: { full?: boolean }) {
  return (
    <span className="rates-attribution">
      <a href="https://www.coingecko.com" target="_blank" rel="noopener noreferrer">
        Powered by CoinGecko
      </a>
      {full && (
        <>
          {' · '}
          <span>
            Source: European Central Bank (via{' '}
            <a href="https://frankfurter.dev" target="_blank" rel="noopener noreferrer">
              Frankfurter
            </a>
            )
          </span>
        </>
      )}
    </span>
  )
}
