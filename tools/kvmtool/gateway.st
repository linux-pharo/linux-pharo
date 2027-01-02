"Given to boot.sh as SETUP: the machine gets a network device, and a gateway of mininet-pharo
(VGGateway) that leads out of the image. MININET_PHARO_PACKAGES is the directory of its
packages. The kernel's command line has to give the device the address 10.0.2.15 and the
gateway 10.0.2.2 (run.sh)."
[ :machine |
| switch gateway device |
[ Metacello new
	baseline: 'MininetPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'MININET_PHARO_PACKAGES');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
switch := (Smalltalk at: #VSSwitch) new.
gateway := (Smalltalk at: #VGGateway) new.
device := LPNetworkDevice hardwareAddress: #[ 2 0 0 0 0 1 ].
device mtu: gateway mtu.
switch
	connect: gateway named: 'gateway';
	connect: device named: 'machine'.
machine networkDevice: device ]
