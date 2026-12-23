/** The list row's text: the start of the draft, each image as its caption (nothing without one). */
export const previewOf = (text: string): string =>
  text
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .trimStart()
    .slice(0, 120)
