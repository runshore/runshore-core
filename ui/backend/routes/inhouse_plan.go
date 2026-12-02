package routes

// inhouse_plan.go (runshore-inhouse-v3a): the Plan for an Inhouse database server. It turns the expected
// data size into a volume and a memory limit, checks the Inhouse cluster has room, and advises.
//   volume = expected data x (1 + headroom%) + the engine's own files, rounded up to whole GiB
//   fits   = memory and copies pass (inhouseCapacity) and the node keeps headroom% of the volume free
// RunShore only advises: when it does not fit, the advice names the shortfall and the two ways forward
// (a cloud scope, or the customer's engineers add storage). It never grows storage itself.

import (
	"fmt"
	"strings"
)

// inhouseEngineBaseMB: room each engine needs for itself (system databases, logs), beside the data.
var inhouseEngineBaseMB = map[string]int{"mysql": 1024, "postgresql": 512, "mongodb": 1024, "sybase": 2048}

type inhousePlan struct {
	Checks    []customerDBCheck `json:"checks"`
	Fits      bool              `json:"fits"`
	Advice    string            `json:"advice"`
	VolumeGiB int               `json:"volumeGiB"`
	Memory    string            `json:"memory"`
}

// inhousePlanServer plans one server of this engine on kctx for expectedMB of data. self = the server's id
// (not counted as a running copy when it starts again).
func inhousePlanServer(cfg inhouseConfig, kctx, scope, engine string, expectedMB int, self string) inhousePlan {
	h := cfg.HeadroomPct
	dataMB := expectedMB * (100 + h) / 100
	needMB := dataMB + inhouseEngineBaseMB[engine]
	p := inhousePlan{VolumeGiB: (needMB + 1023) / 1024, Memory: inhouseEngineMemory[engine].Limit}
	vol := int64(p.VolumeGiB) << 30
	p.Checks = append(p.Checks, customerDBCheck{Status: "PASS", Text: fmt.Sprintf("size: %d MB data + %d%% headroom + %d MB for %s itself = a %d GiB volume; memory up to %s",
		expectedMB, h, inhouseEngineBaseMB[engine], engine, p.VolumeGiB, p.Memory)})
	capChecks, capOK := inhouseCapacity(cfg, kctx, engine, self)
	p.Checks = append(p.Checks, capChecks...)
	diskOK, diskNote := true, ""
	if scope != "kubernetes" {
		p.Checks = append(p.Checks, customerDBCheck{Status: "WARN", Text: fmt.Sprintf("the %d GiB volume comes from %s's disk service; its quota and cost are not checked here", p.VolumeGiB, scope)})
	} else if _, disk, err := inhouseNodeStats(kctx); err != nil || disk < 0 {
		diskOK, diskNote = false, fmt.Sprintf("free disk on %s could not be read, so the size cannot be planned", kctx)
		p.Checks = append(p.Checks, customerDBCheck{Status: "FAIL", Text: diskNote})
	} else {
		keep := vol * int64(100+h) / 100
		switch {
		case disk < vol:
			diskOK = false
			diskNote = fmt.Sprintf("needs a %d GiB volume; %s has %.1f GiB disk free", p.VolumeGiB, kctx, inhouseGiB(disk))
		case disk < keep:
			diskOK = false
			diskNote = fmt.Sprintf("a %d GiB volume fits, but %s would keep less than %d%% headroom (%.1f GiB free, %.1f GiB wanted)", p.VolumeGiB, kctx, h, inhouseGiB(disk), inhouseGiB(keep))
		}
		if diskOK {
			p.Checks = append(p.Checks, customerDBCheck{Status: "PASS", Text: fmt.Sprintf("disk on %s: %.1f GiB free for a %d GiB volume (%d%% headroom kept)", kctx, inhouseGiB(disk), p.VolumeGiB, h)})
		} else {
			p.Checks = append(p.Checks, customerDBCheck{Status: "FAIL", Text: diskNote})
		}
	}
	p.Fits = capOK && diskOK
	switch {
	case p.Fits:
		p.Advice = fmt.Sprintf("Needs a %d GiB volume and up to %s memory on %s: it fits.", p.VolumeGiB, p.Memory, kctx)
	case !diskOK:
		p.Advice = "Does not fit: " + diskNote + ". Move to a cloud scope (ADMIN: Inhouse cluster), or ask your engineers to add storage, then plan again."
	default:
		p.Advice = "Does not fit: " + strings.TrimSuffix(inhouseFirstFail(p.Checks), ".") + ". Stop or drop a copy, or move to a cloud scope (ADMIN: Inhouse cluster), then plan again."
	}
	return p
}
