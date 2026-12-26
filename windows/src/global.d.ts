import type { SSHToolsAPI } from "../electron/preload";

declare global {
  interface Window {
    sshTools: SSHToolsAPI;
  }
}

export {};
