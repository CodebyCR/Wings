window.addEventListener('DOMContentLoaded', (event) => {
  window.wings
    .invokeBinary('read_file')
    .then((_data) => {
      // success
      window.wings.invoke('app_should_close', {
        exitCode: 0
      })
    })
    .catch((_error) => {
      // error
      window.wings.invoke('app_should_close', {
        exitCode: 1
      })
    })
})
