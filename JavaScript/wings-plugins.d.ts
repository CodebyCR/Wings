// Types of the commands behind Wings' plugins (FileSystemPlugin, DialogPlugin, ClipboardPlugin,
// NotificationPlugin, Updater). Copy it next to your wings.d.ts and include it if the app installs them all, or keep
// only the commands it has. Binary: `invokeBinary("fs.read", undefined, { path })` → Blob,
// `invokeBinary("fs.write", bytes, { path })`.
import "./wings";

export interface FileEntry {
  name: string;
  /** For the next command, e.g. `$notes/a.md`. */
  path: string;
  isDirectory: boolean;
  size: number;
  /** Milliseconds since 1970: `new Date(modified)`. */
  modified: number;
}

export interface FileFilter {
  name: string;
  /** Without dot. */
  extensions: string[];
}

export interface MessageOptions {
  title: string;
  message?: string;
  style?: "info" | "warning" | "error";
}

declare module "./wings" {
  interface WingsCommands {
    "fs.readText": { args: { path: string }; result: string };
    "fs.writeText": { args: { path: string; contents: string }; result: null };
    "fs.list": { args: { path: string }; result: FileEntry[] };
    "fs.exists": { args: { path: string }; result: boolean };
    "fs.makeDirectory": { args: { path: string }; result: null };
    "fs.remove": { args: { path: string; recursive?: boolean }; result: null };
    "fs.rename": { args: { from: string; to: string }; result: null };
    /** Paths the user picked; empty if cancelled. */
    "dialog.open": { args: { title?: string; multiple?: boolean; folder?: boolean; filters?: FileFilter[] }; result: string[] };
    /** Null if cancelled. */
    "dialog.save": { args: { title?: string; suggestedName?: string; filters?: FileFilter[] }; result: string | null };
    "dialog.message": { args: MessageOptions; result: boolean };
    /** False if cancelled. */
    "dialog.confirm": { args: MessageOptions; result: boolean };
    /** Null without text. */
    "clipboard.readText": { args: Record<string, never>; result: string | null };
    "clipboard.writeText": { args: { text: string }; result: null };
    /** False if the user doesn't allow notifications. */
    "notification.show": { args: { title: string; body?: string }; result: boolean };
    /** The newer release, or null. */
    "update.check": { args: Record<string, never>; result: { version: string; notes?: string; canInstall: boolean } | null };
    "update.download": { args: Record<string, never>; result: null };
    /** Replaces the app, quits and starts it again: save the user's work first. */
    "update.install": { args: Record<string, never>; result: null };
  }
}
