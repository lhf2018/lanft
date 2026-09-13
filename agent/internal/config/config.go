package config

var (
	Magic         = "LANFT1"
	ProtocolVer   = 1
	TransferPort  = 53317
	LocalPort     = 53318
	DiscoveryPort = 53319
	AnnounceEvery = 3
	PeerTTLSeconds = 15
	TokenTTL      = 5 * 60
	OfferTTL      = 5 * 60
)

func SetPorts(transfer, local, discovery int) {
	if transfer > 0 {
		TransferPort = transfer
	}
	if local > 0 {
		LocalPort = local
	}
	if discovery > 0 {
		DiscoveryPort = discovery
	}
}
