import { useEffect } from 'react'
import { flushFolderBackup, initFolderBackup, scheduleFolderBackup } from '../state/folderBackupStore'
import { useSheetsStore } from '../state/sheetsStore'

/**
 * Folder backup for the running app: picks up the remembered folder, and
 * writes after every change to the stored sheets (the sheets store changes
 * only once a save has landed, so the file always matches storage). A change
 * still waiting is written when the page is hidden.
 */
export function useFolderBackup(): void {
  useEffect(() => {
    void initFolderBackup()
    const unsubscribe = useSheetsStore.subscribe((state, previous) => {
      if (state.sheets !== previous.sheets) scheduleFolderBackup()
    })
    const flushWhenHidden = () => {
      if (document.visibilityState === 'hidden') void flushFolderBackup()
    }
    document.addEventListener('visibilitychange', flushWhenHidden)
    return () => {
      unsubscribe()
      document.removeEventListener('visibilitychange', flushWhenHidden)
    }
  }, [])
}
