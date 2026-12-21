/** Wording differs by platform; behaviour does not. Every shortcut already
 *  accepts either Ctrl or Cmd, so this only decides what the labels say. */
export const isMac = /Mac/.test(navigator.userAgent);

export const FILE_MANAGER = isMac ? "Finder" : "file manager";
