/**
 * A quiet line above the status bar when a newer version is ready. It takes
 * no focus and covers nothing; Update reloads into the new build, and sheets
 * are already saved as they are typed.
 */
export function UpdateNotice({ onUpdate }: { onUpdate: () => void }) {
  return (
    <div className="update-notice" role="status">
      <span>A new version is ready.</span>
      <button type="button" className="update-notice-button" onClick={onUpdate}>
        Update
      </button>
    </div>
  )
}
