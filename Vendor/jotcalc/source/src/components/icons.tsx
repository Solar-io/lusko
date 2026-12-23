/**
 * Inline SVG icons, paths copied from the artboards: stroke currentColor, no
 * icon library. Default 13px at stroke 2; size and stroke are overridable per
 * use via props.
 */

type IconProps = {
  size?: number
  strokeWidth?: number
  className?: string
}

function baseProps({ size = 13, strokeWidth = 2, className }: IconProps) {
  return {
    width: size,
    height: size,
    viewBox: '0 0 24 24',
    fill: 'none',
    stroke: 'currentColor',
    strokeWidth,
    strokeLinecap: 'round' as const,
    strokeLinejoin: 'round' as const,
    'aria-hidden': true,
    className,
  }
}

export function PlusIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M12 5v14M5 12h14" />
    </svg>
  )
}

export function MagnifierIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <circle cx="11" cy="11" r="7" />
      <path d="M20 20l-4.35-4.35" />
    </svg>
  )
}

/** Settings (sidebar footer). */
export function GearIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 14, ...props })}>
      <circle cx="12" cy="12" r="3" />
      <path d="M12 2v3M12 19v3M4.9 4.9l2.1 2.1M17 17l2.1 2.1M2 12h3M19 12h3M4.9 19.1L7 17M17 7l2.1-2.1" />
    </svg>
  )
}

/** Pin toggle: outlined when unpinned, filled when pinned. */
export function StarIcon({ filled = false, ...props }: IconProps & { filled?: boolean }) {
  const { size = 14, strokeWidth = 1.6, className } = props
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill={filled ? 'currentColor' : 'none'}
      stroke="currentColor"
      strokeWidth={strokeWidth}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden
      className={className}
    >
      <path d="M12 3l2.7 5.6 6.1.8-4.5 4.2 1.2 6.1L12 16.8 6.5 19.7l1.2-6.1L3.2 9.4l6.1-.8z" />
    </svg>
  )
}

/** Hide / show the sidebar: a window with its left pane ruled off. */
export function SidebarIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 15, ...props })}>
      <rect x="3" y="4" width="18" height="16" rx="2" />
      <path d="M9 4v16" />
    </svg>
  )
}

/** Show / hide the summary panel: a window with its right pane ruled off. */
export function SummaryIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 15, ...props })}>
      <rect x="3" y="4" width="18" height="16" rx="2" />
      <path d="M15 4v16" />
    </svg>
  )
}

export function DownloadIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M12 4v11M7.5 10.5L12 15l4.5-4.5M5 20h14" />
    </svg>
  )
}

export function UploadIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M12 20V9M7.5 13.5L12 9l4.5 4.5M5 4h14" />
    </svg>
  )
}

export function ChevronDownIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 11, strokeWidth: 2.2, ...props })}>
      <path d="M6 9l6 6 6-6" />
    </svg>
  )
}

/** Dialog close (Settings artboard): 16px. */
export function CloseIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 16, ...props })}>
      <path d="M6 6l12 12M18 6L6 18" />
    </svg>
  )
}

/** A sheet (palette Sheets group). */
export function SheetIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M7 3h7l5 5v13H7z" />
      <path d="M14 3v5h5" />
    </svg>
  )
}

/** Every sheet at once: the backup (palette "Export all sheets"). */
export function BackupIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <rect x="4" y="4" width="16" height="6" rx="1.5" />
      <rect x="4" y="14" width="16" height="6" rx="1.5" />
    </svg>
  )
}

/** ƒx: a function to insert (palette Insert group). */
export function FunctionIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M13 5h-1.5a2.5 2.5 0 0 0-2.5 2.5V19M6 11h7M15 13l5 6M20 13l-5 6" />
    </svg>
  )
}

export function KeyboardIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <rect x="2.5" y="6" width="19" height="12" rx="2" />
      <path d="M6.5 10h1M10.5 10h1M14.5 10h1M6.5 14h11" />
    </svg>
  )
}

/** Release notes (palette: What's new): a ruled list with a mark on each line. */
export function ReleaseNotesIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M9 6h11M9 12h11M9 18h11M4.5 6h.01M4.5 12h.01M4.5 18h.01" />
    </svg>
  )
}

/** Back (Settings: What's new returns to the settings list): 16px. */
export function ChevronLeftIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 16, ...props })}>
      <path d="M15 6l-6 6 6 6" />
    </svg>
  )
}

/** "More" (three dots), filled rather than stroked. */
export function MoreIcon({ size = 15, className }: IconProps) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" aria-hidden className={className}>
      <circle cx="5" cy="12" r="1.8" />
      <circle cx="12" cy="12" r="1.8" />
      <circle cx="19" cy="12" r="1.8" />
    </svg>
  )
}

export function TrashIcon(props: IconProps) {
  return (
    <svg {...baseProps({ strokeWidth: 1.6, ...props })}>
      <path d="M3 6h18M8 6V4a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1v2m2 0v14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V6" />
      <path d="M10 11v6M14 11v6" />
    </svg>
  )
}

/** Warning triangle in front of a ledger row's error reason. */
export function WarningIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M12 4l9 16H3z" />
      <path d="M12 10v4M12 17v.5" />
    </svg>
  )
}

/** Theme mode icons (Light / Dark / Auto) for the three-way theme choice. */
export function SunIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <circle cx="12" cy="12" r="4" />
      <path d="M12 2.5v2.5M12 19v2.5M2.5 12H5M19 12h2.5M5.3 5.3l1.8 1.8M16.9 16.9l1.8 1.8M5.3 18.7l1.8-1.8M16.9 7.1l1.8-1.8" />
    </svg>
  )
}

export function MoonIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M20.5 13.2A8.5 8.5 0 1 1 10.8 3.5a6.6 6.6 0 0 0 9.7 9.7z" />
    </svg>
  )
}

/** Half-filled disc: follows the system. */
export function AutoThemeIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <circle cx="12" cy="12" r="8.5" />
      <path d="M12 3.5a8.5 8.5 0 0 1 0 17z" fill="currentColor" stroke="none" />
    </svg>
  )
}

/** Tick beside the chosen theme card's name. */
export function CheckIcon(props: IconProps) {
  return (
    <svg {...baseProps(props)}>
      <path d="M5 12.5l4.5 4.5L19 7.5" />
    </svg>
  )
}

/** Phone app bar: open the sheet list (MobileEditor artboard, 20px). */
export function SheetsMenuIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 20, ...props })}>
      <path d="M4 7h16M4 12h16M4 17h10" />
    </svg>
  )
}

/** Phone total bar: the summary opens upwards (16px). */
export function ChevronUpIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 16, ...props })}>
      <path d="M6 15l6-6 6 6" />
    </svg>
  )
}

/** Keypad delete key (22px). */
export function BackspaceIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 22, ...props })}>
      <path d="M21 5H9l-6 7 6 7h12a1 1 0 0 0 1-1V6a1 1 0 0 0-1-1z" />
      <path d="M17 9.5l-5 5M12 9.5l5 5" />
    </svg>
  )
}

/** Keypad enter key: a new line (22px, stroke 2.2). */
export function ReturnIcon(props: IconProps) {
  return (
    <svg {...baseProps({ size: 22, strokeWidth: 2.2, ...props })}>
      <path d="M19 5v7a3 3 0 0 1-3 3H6" />
      <path d="M10 11l-4 4 4 4" />
    </svg>
  )
}
