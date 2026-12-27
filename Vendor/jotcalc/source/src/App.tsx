import { useEffect, useRef, useState } from 'react'
import type { ChangeEvent } from 'react'
import { flushSync } from 'react-dom'
import clsx from 'clsx'
import { Sidebar } from './components/Sidebar'
import { SheetHeader } from './components/SheetHeader'
import { Ledger } from './components/Ledger'
import type { LedgerApi } from './components/Ledger'
import { KeyboardLayer } from './components/KeyboardLayer'
import { SettingsDialog } from './components/SettingsDialog'
import { CommandPalette } from './components/CommandPalette'
import { StatusBar } from './components/StatusBar'
import { SummaryPanel, SummarySheet } from './components/SummaryPanel'
import { MobileAppBar } from './components/MobileAppBar'
import { TotalBar } from './components/TotalBar'
import { TokenStrip } from './components/TokenStrip'
import { Keypad } from './components/Keypad'
import { WhatsNewDialog } from './components/WhatsNewDialog'
import { DisclaimerDialog } from './components/DisclaimerDialog'
import { UpdateNotice } from './components/UpdateNotice'
import { FolderBackupNotice } from './components/FolderBackup'
import { AppLogDialog } from './components/AppLogDialog'
import { StartCleanDialog } from './components/StartCleanDialog'
import { BootFailure, SaveFailedNotice } from './components/Failures'
import { failureReason } from './lib/failure'
import type { Failure } from './lib/failure'
import { logEvent } from './services/appLog'
import { useAppHeight } from './hooks/useAppHeight'
import { useAutosave } from './hooks/useAutosave'
import { useFolderBackup } from './hooks/useFolderBackup'
import { useIsPhone } from './hooks/useIsPhone'
import { useRates } from './hooks/useRates'
import { useShellActions } from './hooks/useShellActions'
import { useUpdateAvailable } from './hooks/useUpdateAvailable'
import { useWhatsNewOnLaunch } from './hooks/useWhatsNewOnLaunch'
import { useDisclaimerOnFirstRun } from './hooks/useDisclaimerOnFirstRun'
import { useDocumentStore } from './state/documentStore'
import { bootSession } from './state/sheetSession'
import { summaryVisible, useUiStore } from './state/uiStore'
import { editorElement, switchKeyboard } from './lib/keyboardSwitch'

const closeOverlay = () => useUiStore.getState().closeOverlay()

/**
 * The shell. On a desktop: sidebar | header over ledger (and summary) over the
 * status bar. On a phone (below 768px, M1): one view at a time, the editor
 * (app bar, rows, total bar, token strip, keypad) or the full-screen sheet
 * list. What mounts follows `useIsPhone`; the layout is the `@media` blocks in
 * index.css. State lives in the stores, sheet logic in state/sheetSession.ts,
 * and every action the UI can take in hooks/useShellActions.ts; this component
 * only wires them together.
 */
function App() {
  const ledgerApiRef = useRef<LedgerApi | null>(null)
  const filterRef = useRef<HTMLInputElement | null>(null)
  const fileInputRef = useRef<HTMLInputElement | null>(null)

  const isPhone = useIsPhone()
  const sidebarHidden = useUiStore((state) => state.sidebarHidden)
  const overlay = useUiStore((state) => state.overlay)
  const mobileView = useUiStore((state) => state.mobileView)
  const keypadMode = useUiStore((state) => state.keypadMode)

  const shell = useShellActions({ ledgerApiRef, filterRef, fileInputRef })
  const { actions } = shell

  // Shown when it is open AND the sheet has content (S4). Selected as a
  // boolean, so typing does not re-render the shell.
  const summaryOpen = useUiStore((state) => state.summaryOpen)
  const showSummary = useDocumentStore((state) => summaryVisible(summaryOpen, state.content))

  useRates()
  useAppHeight(isPhone)
  // First start of a new build: the releases this browser has not seen.
  const launchReleases = useWhatsNewOnLaunch()
  // First run: the notice about using the app, once. Its effect runs after What's new's, so it wins.
  const closeDisclaimer = useDisclaimerOnFirstRun(launchReleases.length > 0)
  const { saveState, saveFailure, online } = useAutosave()
  useFolderBackup()
  const updateAvailable = useUpdateAvailable()
  const [bootFailure, setBootFailure] = useState<Failure | null>(null)
  useEffect(() => {
    bootSession().catch((error) => {
      logEvent('error', 'Could not open the sheets:', error)
      setBootFailure(failureReason(error))
    })
  }, [])

  // The summary sheet exists only on a phone. A window widened past the
  // breakpoint with it open would otherwise keep an overlay that is not on
  // screen, and the keyboard layer would stay deaf.
  useEffect(() => {
    if (!isPhone && overlay === 'summary-sheet') closeOverlay()
  }, [isPhone, overlay])

  const onFileChosen = (event: ChangeEvent<HTMLInputElement>) => {
    const input = event.currentTarget
    const file = input.files?.[0]
    // Cleared so that choosing the same file again still fires `change`.
    input.value = ''
    if (file) void shell.importFile(file)
  }

  const insert = (text: string) => ledgerApiRef.current?.insert(text)
  const goToLine = (line: number) => ledgerApiRef.current?.goToLine(line)
  const showSheetList = isPhone && mobileView === 'sheets'

  const supportDialogs = (
    <>
      {overlay === 'app-log' && <AppLogDialog onClose={closeOverlay} returnFocus={editorElement} />}
      {overlay === 'start-clean' && <StartCleanDialog onClose={closeOverlay} returnFocus={editorElement} />}
    </>
  )
  // Nothing to edit: typing into a sheet that can never be saved would lose it.
  if (bootFailure) {
    return (
      <>
        <BootFailure {...bootFailure} />
        {supportDialogs}
      </>
    )
  }

  return (
    <div className={clsx('app-shell', !isPhone && sidebarHidden && 'sidebar-hidden')}>
      {!isPhone && !sidebarHidden && (
        <Sidebar
          filterRef={filterRef}
          settingsOpen={overlay === 'settings'}
          onNewSheet={() => void actions.newSheet()}
          onOpenSheet={shell.openSheet}
          onHide={() => {
            // The button goes with the sidebar: focus its counterpart in the
            // header, or it would fall to <body>.
            flushSync(() => actions.toggleSidebar())
            document.querySelector<HTMLElement>('.sheet-header .show-sidebar-button')?.focus()
          }}
          onOpenSettings={() => actions.openSettings()}
          onLeaveFilter={shell.focusEditor}
        />
      )}
      {showSheetList && (
        <Sidebar
          variant="phone"
          filterRef={filterRef}
          settingsOpen={overlay === 'settings'}
          onNewSheet={() => void actions.newSheet()}
          onOpenSheet={shell.openSheet}
          onHide={() => actions.toggleSidebar()}
          onOpenSettings={() => actions.openSettings()}
          onLeaveFilter={() => filterRef.current?.blur()}
          saveState={saveState}
          online={online}
        />
      )}
      {/* Kept mounted behind the phone's sheet list, so the sheet keeps its
          scroll position and its caret. */}
      <div className="workspace" hidden={showSheetList}>
        {isPhone ? <MobileAppBar actions={actions} onOpenSheets={shell.showSheets} /> : <SheetHeader actions={actions} />}
        <div className="workspace-body">
          <Ledger apiRef={ledgerApiRef} />
          {!isPhone && showSummary && <SummaryPanel onGoToLine={goToLine} />}
        </div>
        {updateAvailable && <UpdateNotice onUpdate={() => window.location.reload()} />}
        <FolderBackupNotice />
        {saveFailure && <SaveFailedNotice {...saveFailure} />}
        {isPhone ? (
          <>
            <TotalBar onOpen={() => useUiStore.getState().openOverlay('summary-sheet')} />
            <TokenStrip
              onInsert={insert}
              systemKeyboard={keypadMode === 'system'}
              onShowKeypad={() => switchKeyboard('keypad')}
            />
            {keypadMode === 'keypad' && (
              <Keypad
                onInsert={insert}
                onBackspace={() => ledgerApiRef.current?.backspace()}
                onSystemKeyboard={() => switchKeyboard('system')}
              />
            )}
          </>
        ) : (
          <StatusBar saveState={saveState} online={online} />
        )}
      </div>
      <SettingsDialog open={overlay === 'settings'} actions={actions} onClose={closeOverlay} />
      <WhatsNewDialog
        open={overlay === 'whats-new'}
        releases={launchReleases}
        onClose={closeOverlay}
        onShowAll={() => actions.openSettings('whats-new')}
        returnFocus={editorElement}
      />
      <DisclaimerDialog open={overlay === 'disclaimer'} onClose={closeDisclaimer} returnFocus={editorElement} />
      <CommandPalette
        open={overlay === 'palette'}
        actions={actions}
        onOpenSheet={shell.openSheet}
        onInsert={(text) => {
          // On a phone the palette can be opened from the sheet list (⌘K):
          // an Insert goes into the editor, so show it first.
          if (useUiStore.getState().mobileView !== 'editor') {
            flushSync(() => useUiStore.getState().setMobileView('editor'))
          }
          insert(text)
        }}
        editorElement={editorElement}
      />
      {isPhone && overlay === 'summary-sheet' && (
        <SummarySheet onClose={closeOverlay} onGoToLine={goToLine} returnFocus={editorElement} />
      )}
      <input
        ref={fileInputRef}
        type="file"
        accept=".json,application/json"
        className="visually-hidden"
        tabIndex={-1}
        aria-hidden
        onChange={onFileChosen}
      />
      {supportDialogs}
      <KeyboardLayer actions={actions} />
    </div>
  )
}

export default App
