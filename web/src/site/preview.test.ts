import { expect, it } from 'vitest'
import { previewOf } from './preview'

it('shows the words after a leading image, or its caption', () => {
  expect(previewOf('![](assets/a.png)\n\nHello there')).toBe('Hello there')
  expect(previewOf('![The gate](assets/a.png) at noon')).toBe('The gate at noon')
  expect(previewOf('![](assets/a.png)')).toBe('')
})

it('leaves other text alone and cuts it at 120', () => {
  expect(previewOf('A [link](https://example.com)!')).toBe('A [link](https://example.com)!')
  expect(previewOf('x'.repeat(200))).toHaveLength(120)
})
