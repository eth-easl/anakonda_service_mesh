import json
import matplotlib
import numpy as np
import os
from matplotlib import pyplot as plt

import aggregated_utilization_common

matplotlib.rcParams['pdf.fonttype'] = 42
matplotlib.rcParams['ps.fonttype'] = 42

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))

experiment_data = [
    {
        "path": os.path.join(SCRIPT_DIR, 'knative_no_istio'),
        "title": "Knative - no service mesh",
    },
    {
        'path': os.path.join(SCRIPT_DIR, 'knative_sidecar_no_policy'),
        "title": "Knative - Istio, no policies",
    },
    {
        'path': os.path.join(SCRIPT_DIR, 'knative_sidecar_policy'),
        "title": "Knative - Istio, with policies",
    },
    {
        'path': os.path.join(SCRIPT_DIR, 'knative_anakonda_no_policy'),
        "title": "Knative - Anakonda, no policies",
    },
    {
        'path': os.path.join(SCRIPT_DIR, 'knative_anakonda_policy'),
        "title": "Knative - Anakonda, with policies",
    }
]


def extractData(column, quantiles):
    yData = {}

    hatches = {}
    hatches_collection = ['', '/', '\\', '//', 'x', '|', '*', 'o', 'O', '.', '*']
    hatchIdx = 0

    for experiment in experiment_data:
        with open(os.path.join(experiment['path'], '../config.json')) as f:
            data = json.load(f)
            cp_node = data['cp_node']
            excluded_nodes = data['excluded_nodes']
            core_count = data['physical_core_count']  # Physical cores
            ram_size = data['dram_size_gb']  # GB

        processed_cp = aggregated_utilization_common.prepareData(os.path.join(experiment["path"], ''),
                                                                 core_count,
                                                                 ram_size,
                                                                 True,
                                                                 cp_node)

        processed_wn = aggregated_utilization_common.prepareData(os.path.join(experiment["path"], ''),
                                                                 core_count,
                                                                 ram_size,
                                                                 False,
                                                                 excluded_nodes)

        yData[f"{experiment['title']}"] = []
        hatches[f"{experiment['title']}"] = []

        for q in quantiles:
            yData[f"{experiment['title']}"].append(processed_wn[column].quantile(q))

        hatches[f"{experiment['title']}"].append(hatches_collection[hatchIdx])
        hatchIdx += 1

    return yData, hatches


def genericPlot(ax, yData, hatches, column, quantiles):
    systems = [f'p{int(x * 100)}' for x in quantiles]

    x = np.arange(len(systems))  # the label locations
    width = 0.1  # the width of the bars
    multiplier = 0

    print(f'Metric: {column}')
    for attribute, measurement in yData.items():
        offset = width * multiplier
        rects = ax.bar(x + offset, measurement, width, label=attribute, hatch=hatches[attribute])
        print(attribute, measurement)
        multiplier += 1
    print()

    if len(quantiles) == 1:
        title_q = f'p{int(quantiles[0] * 100)} '
        ax.set_xticks([])
    else:
        title_q = ""
        ax.set_xticks(x + width, systems)

    if column == "CPUUtilization":
        ax.set_ylabel(f'Averaged per-worker node\n{title_q}CPU usage [cores]')
    else:
        ax.set_ylabel(f'Averaged per-worker node\n{title_q}DRAM usage [GB]')


def plotTogether():
    quantiles = [0.95]

    cpuData, hatches = extractData("CPUUtilization", quantiles)
    memData, _ = extractData("MEMUtilization", quantiles)

    fig = plt.figure(figsize=(6, 3))
    gs = fig.add_gridspec(1, 2, wspace=0.5)
    ax = gs.subplots()

    genericPlot(ax[0], cpuData, hatches, "CPUUtilization", quantiles)
    genericPlot(ax[1], memData, hatches, "MEMUtilization", quantiles)

    fig.subplots_adjust(bottom=0.3)
    handles, labels = ax[0].get_legend_handles_labels()
    fig.legend(handles, labels, loc='lower center', ncols=2)

    ax[0].set_ylim(0, 10)
    ax[0].grid()

    ax[1].set_ylim(0, 15)
    ax[1].grid()

    plt.savefig(os.path.join(SCRIPT_DIR, "aggregated_resources.png"))


plotTogether()
