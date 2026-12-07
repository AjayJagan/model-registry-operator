//go:build aihub_poc_baseline

package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"

	"github.com/opendatahub-io/odh-platform-utilities/framework/testing/module"
	"k8s.io/apimachinery/pkg/runtime/schema"
	"k8s.io/client-go/discovery"
	"k8s.io/client-go/dynamic"
	"k8s.io/client-go/kubernetes"
	"k8s.io/client-go/tools/clientcmd"
)

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run() error {
	if len(os.Args) != 2 {
		return fmt.Errorf("usage: baseline <release-nudge.yaml>")
	}
	operatorImage, platformVersion, kubeconfig := os.Getenv("OPERATOR_IMAGE"), os.Getenv("PLATFORM_VERSION"), os.Getenv("KUBECONFIG")
	if operatorImage == "" || platformVersion == "" || kubeconfig == "" {
		return fmt.Errorf("OPERATOR_IMAGE, PLATFORM_VERSION, and KUBECONFIG are required")
	}

	data, err := os.ReadFile(os.Args[1])
	if err != nil {
		return fmt.Errorf("read operand pins: %w", err)
	}
	var pins map[string]string
	if err := json.Unmarshal(data, &pins); err != nil {
		return fmt.Errorf("decode operand pins: %w", err)
	}
	if len(pins) == 0 {
		return fmt.Errorf("operand pins are required")
	}
	pins["RELATED_IMAGE_ODH_MODEL_REGISTRY_OPERATOR_IMAGE"] = operatorImage

	config, err := clientcmd.BuildConfigFromFlags("", kubeconfig)
	if err != nil {
		return fmt.Errorf("load test cluster configuration: %w", err)
	}
	discoveryClient, err := discovery.NewDiscoveryClientForConfig(config)
	if err != nil {
		return err
	}
	dynamicClient, err := dynamic.NewForConfig(config)
	if err != nil {
		return err
	}
	kubeClient, err := kubernetes.NewForConfig(config)
	if err != nil {
		return err
	}

	service := module.NewService(discoveryClient, dynamicClient, kubeClient)
	result, runErr := service.Run(context.Background(), module.Spec{
		GVK: schema.GroupVersionKind{
			Group: "components.platform.opendatahub.io", Version: "v1alpha1", Kind: "AIHub",
		},
		Name:      "default-aihub",
		Namespace: "opendatahub",
		Deployment: module.DeploymentSpec{
			Name: "aihub-controller-manager", ContainerName: "manager",
		},
		ConfigMap: module.ConfigMapSpec{
			Name: "odh-modelregistry-config",
		},
		Platform: module.PlatformExpectations{
			Phase: module.PhaseReady, Version: platformVersion, ApplicationsNamespace: "opendatahub",
		},
		Images: module.ImageExpectations{
			Controller: operatorImage, Related: pins,
		},
	}, module.RunOptions{})
	encoder := json.NewEncoder(os.Stdout)
	encoder.SetIndent("", "  ")
	if err := encoder.Encode(result); err != nil {
		return fmt.Errorf("write baseline result: %w", err)
	}
	if runErr != nil {
		return runErr
	}
	if !result.Passed() {
		return fmt.Errorf("AI Hub baseline failed")
	}
	return nil
}
