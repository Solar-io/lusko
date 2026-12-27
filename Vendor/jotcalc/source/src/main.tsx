import './services/legacyStorageBoot'
import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.tsx'
import { installAppLog } from './services/appLog'
import { usage } from './services/usage'

installAppLog(window)
usage.appOpened()

// The problem reporter (its own chunk): listens for errors and the report shortcut, and sends any
// report queued while the server was out of reach. Off the start-up path.
void import('./report/reporter').then((m) => m.installReporter()).catch(() => {})

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)

if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    // BASE_URL keeps the registration under the app root on subpath deploys
    // (for example example.com/jotcalc/) and at '/' on root deploys, unchanged.
    navigator.serviceWorker.register(`${import.meta.env.BASE_URL}service-worker.js`).catch((err) => {
      console.warn('SW registration failed', err)
    })
  })
}
