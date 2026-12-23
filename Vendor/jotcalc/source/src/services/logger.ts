/**
 * Opt-in telemetry logger service for JotCalc
 *
 * Provides structured logging for debugging, analytics, and error tracking.
 * All logging is opt-in and can be disabled via user preferences.
 */

export type LogLevel = 'debug' | 'info' | 'warn' | 'error'

export interface LogEntry {
  timestamp: string
  level: LogLevel
  category: string
  message: string
  data?: Record<string, unknown>
  userId?: string
  sessionId?: string
}

export interface LoggerConfig {
  enabled: boolean
  minLevel: LogLevel
  console: boolean
  remote: boolean
  remoteEndpoint?: string
  maxBatchSize: number
  flushInterval: number
}

const DEFAULT_CONFIG: LoggerConfig = {
  enabled: false, // Opt-in by default
  minLevel: 'info',
  console: true,
  remote: false,
  maxBatchSize: 50,
  flushInterval: 30000, // 30 seconds
}

const LEVEL_PRIORITY: Record<LogLevel, number> = {
  debug: 0,
  info: 1,
  warn: 2,
  error: 3,
}

class Logger {
  private config: LoggerConfig
  private buffer: LogEntry[] = []
  private sessionId: string
  private userId?: string
  private flushTimer?: number

  constructor() {
    this.config = this.loadConfig()
    this.sessionId = this.generateSessionId()
    this.setupFlushTimer()
  }

  /**
   * Load logger configuration from localStorage
   */
  private loadConfig(): LoggerConfig {
    try {
      const stored = localStorage.getItem('jotcalc-logger-config')
      if (stored) {
        return { ...DEFAULT_CONFIG, ...JSON.parse(stored) }
      }
    } catch (error) {
      console.error('Failed to load logger config:', error)
    }
    return { ...DEFAULT_CONFIG }
  }

  /**
   * Save logger configuration to localStorage
   */
  private saveConfig(): void {
    try {
      localStorage.setItem('jotcalc-logger-config', JSON.stringify(this.config))
    } catch (error) {
      console.error('Failed to save logger config:', error)
    }
  }

  /**
   * Update logger configuration
   */
  public configure(updates: Partial<LoggerConfig>): void {
    this.config = { ...this.config, ...updates }
    this.saveConfig()

    // Reset flush timer if interval changed
    if (updates.flushInterval !== undefined) {
      this.setupFlushTimer()
    }
  }

  /**
   * Get current logger configuration
   */
  public getConfig(): LoggerConfig {
    return { ...this.config }
  }

  /**
   * Enable logging (user opt-in)
   */
  public enable(): void {
    this.configure({ enabled: true })
  }

  /**
   * Disable logging (user opt-out)
   */
  public disable(): void {
    this.configure({ enabled: false })
    this.flush() // Flush any pending logs before disabling
  }

  /**
   * Set user ID for associating logs with a user
   */
  public setUserId(userId: string | undefined): void {
    this.userId = userId
  }

  /**
   * Generate a unique session ID
   */
  private generateSessionId(): string {
    return `${Date.now()}-${Math.random().toString(36).substr(2, 9)}`
  }

  /**
   * Check if a log level should be logged based on config
   */
  private shouldLog(level: LogLevel): boolean {
    if (!this.config.enabled) return false
    return LEVEL_PRIORITY[level] >= LEVEL_PRIORITY[this.config.minLevel]
  }

  /**
   * Create a log entry
   */
  private createEntry(
    level: LogLevel,
    category: string,
    message: string,
    data?: Record<string, unknown>
  ): LogEntry {
    return {
      timestamp: new Date().toISOString(),
      level,
      category,
      message,
      data,
      userId: this.userId,
      sessionId: this.sessionId,
    }
  }

  /**
   * Log a message
   */
  private log(
    level: LogLevel,
    category: string,
    message: string,
    data?: Record<string, unknown>
  ): void {
    if (!this.shouldLog(level)) return

    const entry = this.createEntry(level, category, message, data)

    // Console output
    if (this.config.console) {
      const logMethod = level === 'debug' ? 'log' : level
      console[logMethod](`[${category}] ${message}`, data || '')
    }

    // Buffer for remote logging
    if (this.config.remote) {
      this.buffer.push(entry)
      if (this.buffer.length >= this.config.maxBatchSize) {
        this.flush()
      }
    }
  }

  /**
   * Log debug message
   */
  public debug(category: string, message: string, data?: Record<string, unknown>): void {
    this.log('debug', category, message, data)
  }

  /**
   * Log info message
   */
  public info(category: string, message: string, data?: Record<string, unknown>): void {
    this.log('info', category, message, data)
  }

  /**
   * Log warning message
   */
  public warn(category: string, message: string, data?: Record<string, unknown>): void {
    this.log('warn', category, message, data)
  }

  /**
   * Log error message
   */
  public error(category: string, message: string, data?: Record<string, unknown>): void {
    this.log('error', category, message, data)
  }

  /**
   * Log a calculation event
   */
  public logCalculation(input: string, output: string, duration: number): void {
    this.info('calculation', 'Calculation completed', {
      input,
      output,
      duration,
    })
  }

  /**
   * Log a theme change event
   */
  public logThemeChange(from: string, to: string): void {
    this.info('theme', 'Theme changed', { from, to })
  }

  /**
   * Log a sheet operation
   */
  public logSheetOperation(operation: string, sheetId: string): void {
    this.info('sheet', `Sheet ${operation}`, { operation, sheetId })
  }

  /**
   * Log an error with stack trace
   */
  public logError(category: string, error: Error, context?: Record<string, unknown>): void {
    this.error(category, error.message, {
      ...context,
      stack: error.stack,
      name: error.name,
    })
  }

  /**
   * Setup automatic flush timer
   */
  private setupFlushTimer(): void {
    if (this.flushTimer) {
      clearInterval(this.flushTimer)
    }

    if (this.config.remote && this.config.flushInterval > 0) {
      this.flushTimer = window.setInterval(() => {
        this.flush()
      }, this.config.flushInterval)
    }
  }

  /**
   * Flush buffered logs to remote endpoint
   */
  public async flush(): Promise<void> {
    if (!this.config.remote || this.buffer.length === 0) {
      return
    }

    const logs = [...this.buffer]
    this.buffer = []

    if (!this.config.remoteEndpoint) {
      console.warn('Logger: No remote endpoint configured, discarding logs')
      return
    }

    try {
      const response = await fetch(this.config.remoteEndpoint, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ logs }),
      })

      if (!response.ok) {
        console.error('Logger: Failed to send logs to remote endpoint', response.statusText)
        // Re-add logs to buffer if send failed
        this.buffer.unshift(...logs)
      }
    } catch (error) {
      console.error('Logger: Error sending logs to remote endpoint', error)
      // Re-add logs to buffer if send failed
      this.buffer.unshift(...logs)
    }
  }

  /**
   * Get buffered logs (for debugging)
   */
  public getBuffer(): LogEntry[] {
    return [...this.buffer]
  }

  /**
   * Clear buffered logs
   */
  public clearBuffer(): void {
    this.buffer = []
  }

  /**
   * Cleanup on app unload
   */
  public cleanup(): void {
    if (this.flushTimer) {
      clearInterval(this.flushTimer)
    }
    this.flush()
  }
}

// Singleton instance
export const logger = new Logger()

// Cleanup on page unload
if (typeof window !== 'undefined') {
  window.addEventListener('beforeunload', () => {
    logger.cleanup()
  })
}
