"Load the machine a kernel runs on from this checkout into the running image
(llvm2pharo must be loaded already; see run.sh)."
| repository |
repository := TonelRepository new directory: (OSEnvironment current at: 'LINUX_PHARO_SRC') asFileReference.
(repository versionWithInfo: (repository versionInfoFromVersionNamed: 'LinuxPharo-Machine')) load.
!
