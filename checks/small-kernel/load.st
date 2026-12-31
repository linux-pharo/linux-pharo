"Load the machine a kernel runs on and its tests from this checkout into the running image
(llvm2pharo must be loaded already; see check.sh)."
| repository |
repository := TonelRepository new directory: (OSEnvironment current at: 'LINUX_PHARO_SRC') asFileReference.
#( 'LinuxPharo-Machine' 'LinuxPharo-Machine-Tests' ) do: [ :name | (repository versionWithInfo: (repository versionInfoFromVersionNamed: name)) load ].
!
