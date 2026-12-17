import fnmatch
import os

import pandas as pd


def experimentStartsFrom(path):
    df = pd.read_csv(path)

    return df['startTime'].min() / 1_000_000  # ns -> ms


def nodeName(file):
    # utilization_user@hp044.utah.cloudlab.us.csv -> hp044
    return file.removeprefix('utilization_').split('@')[-1].split('.')[0]


def prepareData(path, core_count, ram_size, is_control_plane, special_nodes):
    dfs = []

    for file in os.listdir(path):
        if is_control_plane:
            # special_nodes is a string -- single node
            if nodeName(file) != special_nodes:
                continue
        else:
            # special_nodes is an array of nodes to exclude
            if nodeName(file) in special_nodes:
                continue

        if fnmatch.fnmatch(file, '*us.csv'):
            c = pd.read_csv(os.path.join(path, file))

            if ' CPUUtilization' in c.columns:
                c = c.rename(columns={" CPUUtilization": "CPUUtilization"})
            if ' memoryUtilization ' in c.columns:
                c = c.rename(columns={" memoryUtilization ": "memoryUtilization"})
            if 'MemoryUtilization' in c.columns:
                c = c.rename(columns={"MemoryUtilization": "MEMUtilization"})
            if 'NETDownload' in c.columns:
                c = c.drop(["NETDownload"], axis=1)
            if 'NETUpload' in c.columns:
                c = c.drop(["NETUpload"], axis=1)

            dfs.append(c)

    total = dfs[0]
    for idx in range(1, len(dfs)):
        total = pd.merge(total, dfs[idx], how='outer', left_on='Timestamp', right_on='Timestamp')

        total['CPUUtilization_x'] = total['CPUUtilization_x'].fillna(0)
        total['CPUUtilization_y'] = total['CPUUtilization_y'].fillna(0)
        total['MEMUtilization_x'] = total['MEMUtilization_x'].fillna(0)
        total['MEMUtilization_y'] = total['MEMUtilization_y'].fillna(0)

        total['CPUUtilization'] = total['CPUUtilization_x'] + total['CPUUtilization_y']
        total['MEMUtilization'] = total['MEMUtilization_x'] + total['MEMUtilization_y']
        total = total.drop(['CPUUtilization_x', 'CPUUtilization_y', 'MEMUtilization_x', 'MEMUtilization_y'], axis=1)

    total = total.sort_values(by=['Timestamp'])
    total = total[total['Timestamp'] > experimentStartsFrom(f'{path}/experiment_duration_30.csv')]

    total['Timestamp'] -= total['Timestamp'].min()
    # Averaging
    total['CPUUtilization'] /= len(dfs)
    total['MEMUtilization'] /= len(dfs)
    # Relative -> Absolute values
    total['CPUUtilization'] *= (core_count / 100.0)
    total['MEMUtilization'] *= (ram_size / 100.0)

    total = total[(total['Timestamp'] > 0) & (total['Timestamp'] < 1800)]

    total['Timestamp'] -= total['Timestamp'].min()

    return total
