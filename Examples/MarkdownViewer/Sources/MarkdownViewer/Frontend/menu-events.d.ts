// Events the menu sends (main.swift). They have no payload and no type in MarkdownViewerShared.
import "./wings.d.ts";

declare module "./wings.d.ts" {
  interface WingsEvents {
    "menu:open": null;
  }
}
