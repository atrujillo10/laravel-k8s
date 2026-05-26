# Laravel K8s

## Deployment

 En el directorio scripts encontraras lo siguiente:

- `deploy.sh` : Este script se encarga de construir la imagen de docker y desplegar la app en minikube usando helm chart definido en el directorio  charts/laravel-k8s.
- `test.sh` : Este script se encarga de ejecutar los tests definidos en el proyecto para cada path requerido, incluyendo load test para validar el funcionamiento de HPA.

## Delete

 `helm delete laravel -n laravel-prod`

### Notas

Para entornos productivos es recomendable usar nginx como imagen base en lugar de php-fpm.
