"Load the machine a kernel runs on, the loader of user programs and the tests of both from this checkout into the running image
(llvm2pharo must be loaded already; see check.sh)."
| repository |
repository := TonelRepository new directory: (OSEnvironment current at: 'LINUX_PHARO_SRC') asFileReference.
#( 'LinuxPharo-Machine' 'LinuxPharo-Kernel' 'LinuxPharo-User' 'LinuxPharo-Machine-Tests' 'LinuxPharo-Kernel-Tests' 'LinuxPharo-User-Tests' ) do: [ :name | (repository versionWithInfo: (repository versionInfoFromVersionNamed: name)) load ].
!
