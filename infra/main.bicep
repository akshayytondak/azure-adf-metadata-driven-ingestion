// Storage (ADLS Gen2) + Data Factory, joined by a managed identity. No keys or secrets anywhere.
targetScope = 'resourceGroup'

@description('Azure region for all resources.')
param location string = resourceGroup().location

@description('Short prefix used in resource names.')
@minLength(3)
@maxLength(8)
param prefix string = 'mdingest'

@description('Base URL that relative source paths in config/sources.json are resolved against.')
param sourceBaseUrl string = 'https://raw.githubusercontent.com/'

var suffix = uniqueString(resourceGroup().id)
var storageName = toLower('${prefix}${take(suffix, 10)}')
var factoryName = 'adf-${prefix}-${take(suffix, 10)}'
var blobDataContributor = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')
var containers = ['config', 'bronze', 'silver', 'audit']

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  sku: { name: 'Standard_LRS' }
  kind: 'StorageV2'
  properties: {
    isHnsEnabled: true
    allowSharedKeyAccess: false
    allowBlobPublicAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
  }
}

resource blob 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
}

resource container 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = [for c in containers: {
  parent: blob
  name: c
}]

resource factory 'Microsoft.DataFactory/factories@2018-06-01' = {
  name: factoryName
  location: location
  identity: { type: 'SystemAssigned' }
  properties: {
    globalParameters: {
      storageAccountName: { type: 'String', value: storage.name }
    }
  }
}

resource factoryRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: storage
  name: guid(storage.id, factory.id, blobDataContributor)
  properties: {
    roleDefinitionId: blobDataContributor
    principalId: factory.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

// The person deploying needs data access too, to upload the config and read the results.
resource deployerRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: storage
  name: guid(storage.id, deployer().objectId, blobDataContributor)
  properties: {
    roleDefinitionId: blobDataContributor
    principalId: deployer().objectId
  }
}

resource lsHttp 'Microsoft.DataFactory/factories/linkedservices@2018-06-01' = {
  parent: factory
  name: 'ls_http_source'
  properties: {
    type: 'HttpServer'
    typeProperties: {
      url: sourceBaseUrl
      authenticationType: 'Anonymous'
      enableServerCertificateValidation: true
    }
  }
}

resource lsLake 'Microsoft.DataFactory/factories/linkedservices@2018-06-01' = {
  parent: factory
  name: 'ls_lake'
  properties: {
    type: 'AzureBlobFS'
    typeProperties: {
      url: storage.properties.primaryEndpoints.dfs // URL only = managed identity auth
    }
  }
}

resource dsConfig 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'ds_config_json'
  properties: {
    type: 'Json'
    linkedServiceName: { referenceName: lsLake.name, type: 'LinkedServiceReference' }
    typeProperties: {
      location: { type: 'AzureBlobFSLocation', fileSystem: 'config', fileName: 'sources.json' }
    }
  }
}

resource dsHttp 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'ds_http_binary'
  properties: {
    type: 'Binary'
    linkedServiceName: { referenceName: lsHttp.name, type: 'LinkedServiceReference' }
    parameters: { relativeUrl: { type: 'String' } }
    typeProperties: {
      location: {
        type: 'HttpServerLocation'
        relativeUrl: { value: '@dataset().relativeUrl', type: 'Expression' }
      }
    }
  }
}

resource dsBronzeBinary 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'ds_bronze_binary'
  properties: {
    type: 'Binary'
    linkedServiceName: { referenceName: lsLake.name, type: 'LinkedServiceReference' }
    parameters: { folder: { type: 'String' }, file: { type: 'String' } }
    typeProperties: {
      location: {
        type: 'AzureBlobFSLocation'
        fileSystem: 'bronze'
        folderPath: { value: '@dataset().folder', type: 'Expression' }
        fileName: { value: '@dataset().file', type: 'Expression' }
      }
    }
  }
}

resource dsBronzeCsv 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'ds_bronze_csv'
  properties: {
    type: 'DelimitedText'
    linkedServiceName: { referenceName: lsLake.name, type: 'LinkedServiceReference' }
    parameters: { folder: { type: 'String' }, file: { type: 'String' } }
    typeProperties: {
      location: {
        type: 'AzureBlobFSLocation'
        fileSystem: 'bronze'
        folderPath: { value: '@dataset().folder', type: 'Expression' }
        fileName: { value: '@dataset().file', type: 'Expression' }
      }
      columnDelimiter: ','
      quoteChar: '"'
      escapeChar: '"'
      firstRowAsHeader: false
    }
  }
}

resource dsSilver 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'ds_silver_parquet'
  properties: {
    type: 'Parquet'
    linkedServiceName: { referenceName: lsLake.name, type: 'LinkedServiceReference' }
    parameters: { folder: { type: 'String' }, file: { type: 'String' } }
    typeProperties: {
      location: {
        type: 'AzureBlobFSLocation'
        fileSystem: 'silver'
        folderPath: { value: '@dataset().folder', type: 'Expression' }
        fileName: { value: '@dataset().file', type: 'Expression' }
      }
      compressionCodec: 'snappy'
    }
  }
}

resource pipeline 'Microsoft.DataFactory/factories/pipelines@2018-06-01' = {
  parent: factory
  name: 'pl_ingest_from_metadata'
  properties: loadJsonContent('../adf/pl_ingest_from_metadata.json')
  dependsOn: [dsConfig, dsHttp, dsBronzeBinary, dsBronzeCsv, dsSilver]
}

// Created in the Stopped state, so nothing runs (or costs money) until you start it.
resource trigger 'Microsoft.DataFactory/factories/triggers@2018-06-01' = {
  parent: factory
  name: 'tr_daily'
  properties: {
    type: 'ScheduleTrigger'
    typeProperties: {
      recurrence: { frequency: 'Day', interval: 1, startTime: '2026-01-01T06:00:00Z', timeZone: 'UTC' }
    }
    pipelines: [
      { pipelineReference: { referenceName: pipeline.name, type: 'PipelineReference' } }
    ]
  }
}

output storageAccountName string = storage.name
output factoryName string = factory.name
output factoryId string = factory.id
