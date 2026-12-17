import matplotlib
import matplotlib.pyplot as plt
import os
import pandas as pd
from enum import Enum
from scipy import stats

matplotlib.rcParams['pdf.fonttype'] = 42
matplotlib.rcParams['ps.fonttype'] = 42

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))


def cdf(df, column):
    df['density'] = 1 / df.shape[0]
    df = df.groupby(column).sum(numeric_only=True)

    res = df['density'].cumsum()

    # make sure CDF starts from zero
    index = res.index[0]
    if index > 0:
        res[index] = 0.0

    return res


def getCurve(path):
    df = pd.read_csv(path)

    df = df[~df.invocationID.str.contains("^min[0-9]\\.", regex=True)]

    failure_ratio = (df[df['connectionTimeout'] | df['functionTimeout']].shape[0] / df.shape[0]) * 100

    print(path)
    print(f"Failure percentage: {failure_ratio} %")

    df['function_hash'] = df['instance'].str.split("-").str[2]
    df = df.reset_index(drop=True)
    df['slowdown'] = df['responseTime'] / df['requestedDuration']

    print(f"Number of instances created: {df['instance'].nunique()}")

    df = df[df['slowdown'] >= 1]

    print(path)
    print(f"p50: {df['slowdown'].quantile(0.5)}")
    print(f"p95: {df['slowdown'].quantile(0.95)}")
    print(f"p99: {df['slowdown'].quantile(0.99)}")
    print("---------------------------------------")

    return cdf(df, 'slowdown'), failure_ratio


def formatMeasurement(path, title, line_style):
    distribution, failure_rate = getCurve(path)

    return {
        'cdf': distribution,
        'failure_rate': failure_rate,
        'title': f'{title}',
        'line_style': line_style,
    }


def prepareDataAzure200():
    data = []

    #########################################
    # KNATIVE BASELINE
    #########################################
    data.append(formatMeasurement(
        os.path.join(SCRIPT_DIR, 'knative_no_istio', 'experiment_duration_30.csv'),
        f'Knative - no service mesh',
        'solid'
    ))
    data.append(formatMeasurement(
        os.path.join(SCRIPT_DIR, 'knative_sidecar_no_policy', 'experiment_duration_30.csv'),
        f'Knative - Istio, no policies',
        'dotted'
    ))
    data.append(formatMeasurement(
        os.path.join(SCRIPT_DIR, 'knative_sidecar_policy', 'experiment_duration_30.csv'),
        f'Knative - Istio, with policies',
        'dotted'
    ))

    #########################################
    # KNATIVE ANAKONDA
    ########################################
    data.append(formatMeasurement(
        os.path.join(SCRIPT_DIR, 'knative_anakonda_no_policy', 'experiment_duration_30.csv'),
        f'Knative - Anakonda, no policies',
        'solid'
    ))
    data.append(formatMeasurement(
        os.path.join(SCRIPT_DIR, 'knative_anakonda_policy', 'experiment_duration_30.csv'),
        f'Knative - Anakonda, with policies',
        'solid'
    ))

    return data


def genericPlot():
    name_prefix = ''
    data_to_plot = prepareDataAzure200()
    plotSingle(data_to_plot, name_prefix)


def plotSingle(data_to_plot, name_prefix):
    plt.figure(figsize=(6, 3))

    for p in data_to_plot:
        plt.plot(p['cdf'], label=f"{p['title']}", linestyle=p['line_style'])

    plt.xlabel("Per-invocation slowdown")

    plt.ylabel("CDF")

    plt.xscale('log')
    plt.xlim([0.75, 1e6 * 1.25])

    plt.legend()
    plt.grid()

    plt.tight_layout()

    plt.savefig(os.path.join(SCRIPT_DIR, f"{name_prefix}per_invocation_slowdown.png"))


genericPlot()
