"Load the user-space classes and the fork experiment from this checkout into the running
image and save it (llvm2pharo must be loaded already; see run.sh)."
| load |
load := [ :directory :name |
        | repository |
        repository := TonelRepository new directory: directory asFileReference.
        (repository versionWithInfo: (repository versionInfoFromVersionNamed: name)) load ].
load value: (OSEnvironment current at: 'LINUX_PHARO_SRC') value: 'LinuxPharo-Machine'.
load value: (OSEnvironment current at: 'LINUX_PHARO_SRC') value: 'LinuxPharo-Kernel'.
load value: (OSEnvironment current at: 'LINUX_PHARO_SRC') value: 'LinuxPharo-User'.
load value: (OSEnvironment current at: 'FORK_SRC') value: 'LinuxPharo-ForkExperiment'.
!
Smalltalk snapshot: true andQuit: true.
!
