const blocks = Array.from({ length: 10 }, (_, index) => {
  const block = document.createElement('i')
  block.style.setProperty('--value', 2 ** index)
  document.getElementById('blocks').append(block)
  return block
})
